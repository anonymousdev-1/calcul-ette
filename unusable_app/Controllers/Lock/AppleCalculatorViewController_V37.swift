//
//  AppleCalculatorViewController_V37.swift
//  unusable_app
//
//  V36: Apple-style iOS Calculator decoy & secret vault unlocker, designed using
//  the Apple Human Interface Guidelines (`Neel-Sh/Apple-HIG`):
//    - Purpose & Craft: pure OLED black canvas, trailing monospaced-digit SF Pro
//      readout with upper expression history line, circular tactile keys (>= 44pt),
//      wide-pill `0`, localized French decimal `,`, and matched SF Symbols weights.
//    - Mandatory press feedback: instant brighten on touch-down + smooth ease-out
//      release, active operator inversion (white fill + orange symbol), light haptics.
//    - Standard gestures & accessibility: swipe on display to delete last digit,
//      context-menu Copy on display, Dynamic Type-aware scaling, VoiceOver labels,
//      and Reduce Motion compliance.
//    - Secret unlock: typing the real app passcode followed by `=` unlocks the app.
//

import UIKit

final class AppleCalculatorViewController_V37: UIViewController {

    var onSecretUnlock: (() -> Void)?
    var isPreviewMode: Bool = false

    // MARK: - Calculator Palette (Apple iOS Calculator Dark Appearance)

    private enum KeyKind {
        case utility     // Light gray (#A5A5A5), black label
        case digit       // Dark charcoal (#333333), white label
        case op          // Apple Calculator orange (#FF9F0A), white symbol (inverts when active)
    }

    private enum CalcOp: Equatable {
        case add, subtract, multiply, divide

        var symbolText: String {
            switch self {
            case .add: return "+"
            case .subtract: return "−"
            case .multiply: return "×"
            case .divide: return "÷"
            }
        }
    }

    // MARK: - Arithmetic & Secret Sequence State

    private var displayString: String = "0"
    private var rawTypedDigits: String = ""
    private var accumulator: Double?
    private var pendingOp: CalcOp?
    private var lastRepeatedOp: CalcOp?
    private var lastRepeatedOperand: Double?
    private var enteringNewNumber: Bool = true
    private var hasError: Bool = false

    // MARK: - UI Elements

    private let containerView = UIView()
    private let previewBanner = UIButton(type: .system)
    private let displayArea = UIView()
    private let expressionLabel = UILabel()
    private let displayLabel = UILabel()
    private let keypadStack = UIStackView()

    private var clearKeyButton: CalculatorKeyButton!
    private var operatorButtons: [CalcOp: CalculatorKeyButton] = [:]
    private var roundButtons: [CalculatorKeyButton] = []

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = .black
        setupLayout()
        setupDisplayGestures()
        refreshDisplay()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        containerView.layoutIfNeeded()
        keypadStack.layoutIfNeeded()
        for btn in roundButtons {
            btn.updateCornerShape()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        containerView.layoutIfNeeded()
        keypadStack.layoutIfNeeded()
        for btn in roundButtons {
            btn.updateCornerShape()
        }
    }

    // MARK: - HIG Layout (Compact iPhone + Regular iPad Safe-Area Grid)

    private func setupLayout() {
        containerView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(containerView)

        displayArea.translatesAutoresizingMaskIntoConstraints = false
        containerView.addSubview(displayArea)

        expressionLabel.translatesAutoresizingMaskIntoConstraints = false
        expressionLabel.textAlignment = .right
        expressionLabel.textColor = UIColor(white: 0.58, alpha: 1.0)
        expressionLabel.font = .monospacedDigitSystemFont(ofSize: 24, weight: .regular)
        expressionLabel.adjustsFontSizeToFitWidth = true
        expressionLabel.minimumScaleFactor = 0.6
        expressionLabel.numberOfLines = 1
        expressionLabel.isAccessibilityElement = true
        expressionLabel.accessibilityLabel = "Expression précédente"

        displayLabel.translatesAutoresizingMaskIntoConstraints = false
        displayLabel.textAlignment = .right
        displayLabel.textColor = .white
        displayLabel.font = .monospacedDigitSystemFont(ofSize: 80, weight: .light)
        displayLabel.adjustsFontSizeToFitWidth = true
        displayLabel.minimumScaleFactor = 0.38
        displayLabel.baselineAdjustment = .alignBaselines
        displayLabel.numberOfLines = 1
        displayLabel.isUserInteractionEnabled = true
        displayLabel.isAccessibilityElement = true
        displayLabel.accessibilityTraits = [.staticText, .updatesFrequently]
        displayLabel.accessibilityLabel = "Résultat"

        displayArea.addSubview(expressionLabel)
        displayArea.addSubview(displayLabel)

        keypadStack.translatesAutoresizingMaskIntoConstraints = false
        keypadStack.axis = .vertical
        keypadStack.distribution = .fillEqually
        keypadStack.spacing = 12
        containerView.addSubview(keypadStack)

        // Build classic 5-row Apple Calculator keypad
        let acBtn = makeKey(title: "AC", symbol: nil, kind: .utility, accessibility: "Tout effacer") { [weak self] in
            self?.handleClear()
        }
        clearKeyButton = acBtn

        let signBtn = makeKey(title: nil, symbol: "plus.forwardslash.minus", kind: .utility, accessibility: "Plus ou moins") { [weak self] in
            self?.handleToggleSign()
        }
        let pctBtn = makeKey(title: nil, symbol: "percent", kind: .utility, accessibility: "Pourcentage") { [weak self] in
            self?.handlePercent()
        }
        let divBtn = makeOpKey(.divide, symbol: "divide", accessibility: "Diviser")
        let mulBtn = makeOpKey(.multiply, symbol: "multiply", accessibility: "Multiplier")
        let subBtn = makeOpKey(.subtract, symbol: "minus", accessibility: "Soustraire")
        let addBtn = makeOpKey(.add, symbol: "plus", accessibility: "Additionner")
        let eqBtn = makeKey(title: nil, symbol: "equal", kind: .op, accessibility: "Égal") { [weak self] in
            self?.handleEquals()
        }

        let d7 = makeDigitKey("7", accessibility: "Sept")
        let d8 = makeDigitKey("8", accessibility: "Huit")
        let d9 = makeDigitKey("9", accessibility: "Neuf")
        let d4 = makeDigitKey("4", accessibility: "Quatre")
        let d5 = makeDigitKey("5", accessibility: "Cinq")
        let d6 = makeDigitKey("6", accessibility: "Six")
        let d1 = makeDigitKey("1", accessibility: "Un")
        let d2 = makeDigitKey("2", accessibility: "Deux")
        let d3 = makeDigitKey("3", accessibility: "Trois")

        let d0 = CalculatorKeyButton(title: "0", symbolName: nil, kind: .digit, isWideZero: true)
        d0.accessibilityLabel = "Zéro"
        d0.onTap = { [weak self] in self?.handleDigit("0") }
        roundButtons.append(d0)

        let decBtn = makeKey(title: ",", symbol: nil, kind: .digit, accessibility: "Virgule décimale") { [weak self] in
            self?.handleDecimal()
        }

        let row1 = makeRow([acBtn, signBtn, pctBtn, divBtn])
        let row2 = makeRow([d7, d8, d9, mulBtn])
        let row3 = makeRow([d4, d5, d6, subBtn])
        let row4 = makeRow([d1, d2, d3, addBtn])

        // Row 5: wide 2-column `0` pill + `,` + `=`
        let row5 = UIView()
        row5.translatesAutoresizingMaskIntoConstraints = false
        d0.translatesAutoresizingMaskIntoConstraints = false
        decBtn.translatesAutoresizingMaskIntoConstraints = false
        eqBtn.translatesAutoresizingMaskIntoConstraints = false
        row5.addSubview(d0)
        row5.addSubview(decBtn)
        row5.addSubview(eqBtn)

        keypadStack.addArrangedSubview(row1)
        keypadStack.addArrangedSubview(row2)
        keypadStack.addArrangedSubview(row3)
        keypadStack.addArrangedSubview(row4)
        keypadStack.addArrangedSubview(row5)

        let spacing: CGFloat = 12
        // Square aspect on regular circular keys keeps keypad proportional across devices
        let widthConstraint = containerView.widthAnchor.constraint(lessThanOrEqualToConstant: 416)
        let fillWidth = containerView.widthAnchor.constraint(equalTo: view.safeAreaLayoutGuide.widthAnchor, constant: -28)
        fillWidth.priority = .defaultHigh

        NSLayoutConstraint.activate([
            containerView.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            widthConstraint,
            fillWidth,
            containerView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            containerView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -14),

            displayArea.topAnchor.constraint(equalTo: containerView.topAnchor),
            displayArea.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: 8),
            displayArea.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -8),
            displayArea.bottomAnchor.constraint(equalTo: keypadStack.topAnchor, constant: -14),

            displayLabel.leadingAnchor.constraint(equalTo: displayArea.leadingAnchor),
            displayLabel.trailingAnchor.constraint(equalTo: displayArea.trailingAnchor),
            displayLabel.bottomAnchor.constraint(equalTo: displayArea.bottomAnchor),
            displayLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 84),

            expressionLabel.leadingAnchor.constraint(equalTo: displayArea.leadingAnchor),
            expressionLabel.trailingAnchor.constraint(equalTo: displayArea.trailingAnchor),
            expressionLabel.bottomAnchor.constraint(equalTo: displayLabel.topAnchor, constant: -2),

            keypadStack.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            keypadStack.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            keypadStack.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),

            // Keep keys circular: 4 columns with 3*12pt spacing, 5 rows with 4*12pt spacing
            d7.heightAnchor.constraint(equalTo: d7.widthAnchor),

            // Row 5 layout matching columns 0..1 (d0), column 2 (decBtn), column 3 (eqBtn)
            d0.topAnchor.constraint(equalTo: row5.topAnchor),
            d0.bottomAnchor.constraint(equalTo: row5.bottomAnchor),
            d0.leadingAnchor.constraint(equalTo: row5.leadingAnchor),

            decBtn.topAnchor.constraint(equalTo: row5.topAnchor),
            decBtn.bottomAnchor.constraint(equalTo: row5.bottomAnchor),
            decBtn.leadingAnchor.constraint(equalTo: d0.trailingAnchor, constant: spacing),
            decBtn.widthAnchor.constraint(equalTo: d1.widthAnchor),

            eqBtn.topAnchor.constraint(equalTo: row5.topAnchor),
            eqBtn.bottomAnchor.constraint(equalTo: row5.bottomAnchor),
            eqBtn.leadingAnchor.constraint(equalTo: decBtn.trailingAnchor, constant: spacing),
            eqBtn.trailingAnchor.constraint(equalTo: row5.trailingAnchor),
            eqBtn.widthAnchor.constraint(equalTo: d1.widthAnchor)
        ])

        if isPreviewMode {
            var cfg = UIButton.Configuration.filled()
            cfg.title = "Aperçu Calculatrice · Tapez votre code + « = » ou touchez ici pour fermer"
            cfg.image = UIImage(systemName: "eye.slash.fill")
            cfg.imagePadding = 6
            cfg.buttonSize = .mini
            cfg.cornerStyle = .capsule
            cfg.baseBackgroundColor = UIColor(white: 0.18, alpha: 0.95)
            cfg.baseForegroundColor = UIColor(white: 0.88, alpha: 1.0)
            previewBanner.configuration = cfg
            previewBanner.translatesAutoresizingMaskIntoConstraints = false
            previewBanner.addTarget(self, action: #selector(onClosePreviewTap), for: .touchUpInside)
            containerView.addSubview(previewBanner)
            NSLayoutConstraint.activate([
                previewBanner.topAnchor.constraint(equalTo: containerView.topAnchor, constant: 4),
                previewBanner.centerXAnchor.constraint(equalTo: containerView.centerXAnchor),
                previewBanner.leadingAnchor.constraint(greaterThanOrEqualTo: containerView.leadingAnchor),
                previewBanner.trailingAnchor.constraint(lessThanOrEqualTo: containerView.trailingAnchor)
            ])
        }
    }

    @objc private func onClosePreviewTap() {
        ThemeManager.shared.haptic()
        if presentingViewController != nil {
            dismiss(animated: true)
        } else {
            onSecretUnlock?()
        }
    }

    private func makeRow(_ buttons: [UIView]) -> UIStackView {
        let s = UIStackView(arrangedSubviews: buttons)
        s.axis = .horizontal
        s.distribution = .fillEqually
        s.spacing = 12
        return s
    }

    private func makeDigitKey(_ digit: String, accessibility: String) -> CalculatorKeyButton {
        makeKey(title: digit, symbol: nil, kind: .digit, accessibility: accessibility) { [weak self] in
            self?.handleDigit(digit)
        }
    }

    private func makeOpKey(_ op: CalcOp, symbol: String, accessibility: String) -> CalculatorKeyButton {
        let btn = makeKey(title: nil, symbol: symbol, kind: .op, accessibility: accessibility) { [weak self] in
            self?.handleOperator(op)
        }
        operatorButtons[op] = btn
        return btn
    }

    private func makeKey(title: String?, symbol: String?, kind: KeyKind, accessibility: String, action: @escaping () -> Void) -> CalculatorKeyButton {
        let btn = CalculatorKeyButton(title: title, symbolName: symbol, kind: kind, isWideZero: false)
        btn.accessibilityLabel = accessibility
        btn.onTap = action
        roundButtons.append(btn)
        return btn
    }

    // MARK: - Display Gestures (Swipe-to-Delete + Context Menu Copy)

    private func setupDisplayGestures() {
        let swipeLeft = UISwipeGestureRecognizer(target: self, action: #selector(handleBackspaceSwipe))
        swipeLeft.direction = .left
        let swipeRight = UISwipeGestureRecognizer(target: self, action: #selector(handleBackspaceSwipe))
        swipeRight.direction = .right
        displayArea.addGestureRecognizer(swipeLeft)
        displayArea.addGestureRecognizer(swipeRight)

        let interaction = UIContextMenuInteraction(delegate: self)
        displayLabel.addInteraction(interaction)
    }

    @objc private func handleBackspaceSwipe() {
        guard !enteringNewNumber, !hasError else { return }
        ThemeManager.shared.haptic(.light)
        if !rawTypedDigits.isEmpty {
            rawTypedDigits.removeLast()
        }
        if displayString.count <= 1 || (displayString.count == 2 && displayString.hasPrefix("-")) {
            displayString = "0"
            enteringNewNumber = true
        } else {
            displayString.removeLast()
        }
        refreshDisplay()
    }

    // MARK: - Calculator Engine + Secret Passcode Detection

    private func handleDigit(_ digit: String) {
        ThemeManager.shared.haptic(.light)
        if hasError {
            resetAllState()
        }

        if enteringNewNumber {
            rawTypedDigits = digit
            displayString = digit
            enteringNewNumber = false
        } else {
            if rawTypedDigits.count < 16 {
                rawTypedDigits.append(digit)
            }
            let maxDigits = displayString.contains(".") ? 10 : 9
            let currentDigits = displayString.filter { $0.isNumber }.count
            guard currentDigits < maxDigits else {
                refreshDisplay()
                return
            }
            if displayString == "0" {
                displayString = digit
            } else if displayString == "-0" {
                displayString = "-" + digit
            } else {
                displayString.append(digit)
            }
        }
        updateOperatorHighlight(active: nil)
        refreshDisplay()
    }

    private func handleDecimal() {
        ThemeManager.shared.haptic(.light)
        if hasError { resetAllState() }
        rawTypedDigits = ""
        if enteringNewNumber {
            displayString = "0."
            enteringNewNumber = false
        } else if !displayString.contains(".") {
            displayString.append(".")
        }
        updateOperatorHighlight(active: nil)
        refreshDisplay()
    }

    private func handleClear() {
        ThemeManager.shared.haptic(.light)
        let isAllClear = enteringNewNumber && displayString == "0" && accumulator == nil && pendingOp == nil
        if !enteringNewNumber && displayString != "0" && !isAllClear {
            // Single `C` clears current entry first, keeping pending operation (Apple Calculator behavior)
            displayString = "0"
            rawTypedDigits = ""
            enteringNewNumber = true
            if let op = pendingOp {
                updateOperatorHighlight(active: op)
            }
        } else {
            resetAllState()
        }
        refreshDisplay()
    }

    private func resetAllState() {
        displayString = "0"
        rawTypedDigits = ""
        accumulator = nil
        pendingOp = nil
        lastRepeatedOp = nil
        lastRepeatedOperand = nil
        enteringNewNumber = true
        hasError = false
        expressionLabel.text = nil
        updateOperatorHighlight(active: nil)
    }

    private func handleToggleSign() {
        ThemeManager.shared.haptic(.light)
        guard !hasError else { return }
        rawTypedDigits = ""
        if enteringNewNumber && displayString == "0" {
            displayString = "-0"
            enteringNewNumber = false
        } else if displayString.hasPrefix("-") {
            displayString.removeFirst()
        } else {
            displayString = "-" + displayString
        }
        refreshDisplay()
    }

    private func handlePercent() {
        ThemeManager.shared.haptic(.light)
        guard !hasError, let val = Double(displayString) else { return }
        rawTypedDigits = ""
        let result: Double
        if let acc = accumulator, let op = pendingOp, (op == .add || op == .subtract) {
            result = acc * (val / 100.0)
        } else {
            result = val / 100.0
        }
        displayString = canonicalString(from: result)
        enteringNewNumber = true
        refreshDisplay()
    }

    private func handleOperator(_ op: CalcOp) {
        ThemeManager.shared.haptic(.light)
        if hasError { resetAllState() }
        rawTypedDigits = ""
        lastRepeatedOp = nil
        lastRepeatedOperand = nil

        let currentValue = Double(displayString) ?? 0
        if let existingOp = pendingOp, !enteringNewNumber, let acc = accumulator {
            if let computed = evaluate(lhs: acc, op: existingOp, rhs: currentValue) {
                accumulator = computed
                displayString = canonicalString(from: computed)
            } else {
                triggerError()
                return
            }
        } else if accumulator == nil {
            accumulator = currentValue
        }

        pendingOp = op
        enteringNewNumber = true
        if let acc = accumulator {
            expressionLabel.text = "\(formattedForDisplay(canonicalString(from: acc))) \(op.symbolText)"
        }
        updateOperatorHighlight(active: op)
        refreshDisplay()
    }

    private func handleEquals() {
        // 1. Check Secret Passcode Unlock FIRST (`<vrai code> + =` when not mid-operation)!
        if pendingOp == nil, let secret = AppSettings.shared.appPasscode, !secret.isEmpty {
            let cleanShownDigits: String? = {
                guard !displayString.contains("."),
                      !displayString.hasPrefix("-"),
                      !enteringNewNumber else { return nil }
                return displayString
            }()
            if rawTypedDigits == secret || cleanShownDigits == secret {
                ThemeManager.shared.notificationHaptic(.success)
                rawTypedDigits = ""
                onSecretUnlock?()
                return
            }
        }

        ThemeManager.shared.haptic(.medium)
        rawTypedDigits = ""
        guard !hasError else { return }

        let currentValue = Double(displayString) ?? 0
        if let op = pendingOp, let acc = accumulator {
            let lhsText = formattedForDisplay(canonicalString(from: acc))
            let rhsText = formattedForDisplay(canonicalString(from: currentValue))
            guard let result = evaluate(lhs: acc, op: op, rhs: currentValue) else {
                triggerError()
                return
            }
            expressionLabel.text = "\(lhsText) \(op.symbolText) \(rhsText)"
            displayString = canonicalString(from: result)
            lastRepeatedOp = op
            lastRepeatedOperand = currentValue
            accumulator = nil
            pendingOp = nil
            enteringNewNumber = true
            updateOperatorHighlight(active: nil)
            refreshDisplay()
        } else if let repOp = lastRepeatedOp, let repVal = lastRepeatedOperand {
            let lhsText = formattedForDisplay(canonicalString(from: currentValue))
            let rhsText = formattedForDisplay(canonicalString(from: repVal))
            guard let result = evaluate(lhs: currentValue, op: repOp, rhs: repVal) else {
                triggerError()
                return
            }
            expressionLabel.text = "\(lhsText) \(repOp.symbolText) \(rhsText)"
            displayString = canonicalString(from: result)
            enteringNewNumber = true
            refreshDisplay()
        } else {
            enteringNewNumber = true
            refreshDisplay()
        }
    }

    private func evaluate(lhs: Double, op: CalcOp, rhs: Double) -> Double? {
        let res: Double
        switch op {
        case .add: res = lhs + rhs
        case .subtract: res = lhs - rhs
        case .multiply: res = lhs * rhs
        case .divide:
            guard rhs != 0 else { return nil }
            res = lhs / rhs
        }
        guard res.isFinite else { return nil }
        return res
    }

    private func triggerError() {
        hasError = true
        displayString = "Erreur"
        rawTypedDigits = ""
        accumulator = nil
        pendingOp = nil
        enteringNewNumber = true
        updateOperatorHighlight(active: nil)
        ThemeManager.shared.notificationHaptic(.error)
        refreshDisplay()
    }

    private func canonicalString(from value: Double) -> String {
        if value == 0 { return "0" }
        let absVal = abs(value)
        if absVal >= 1e9 || (absVal > 0 && absVal < 1e-7) {
            return String(format: "%.5e", value)
        }
        if value.rounded() == value && absVal < 1e12 {
            return String(format: "%.0f", value)
        }
        var s = String(format: "%.8f", value)
        while s.contains(".") && (s.hasSuffix("0") || s.hasSuffix(".")) {
            let dropped = s.removeLast()
            if dropped == "." { break }
        }
        return s
    }

    private func formattedForDisplay(_ raw: String) -> String {
        if raw == "Erreur" { return raw }
        if raw.contains("e") {
            return raw.replacingOccurrences(of: ".", with: ",")
        }
        let isNegative = raw.hasPrefix("-")
        let unsigned = isNegative ? String(raw.dropFirst()) : raw
        let parts = unsigned.split(separator: ".", omittingEmptySubsequences: false)
        let intPart = String(parts.first ?? "0")

        // Group integer digits by 3 with narrow space (`12 345`)
        var grouped = ""
        for (idx, ch) in intPart.reversed().enumerated() {
            if idx > 0 && idx % 3 == 0 {
                grouped.append("\u{202F}")
            }
            grouped.append(ch)
        }
        var formatted = String(grouped.reversed())
        if parts.count > 1 {
            formatted += "," + String(parts[1])
        }
        if isNegative {
            formatted = "−" + formatted
        }
        return formatted
    }

    private func refreshDisplay() {
        let shown = hasError ? "Erreur" : formattedForDisplay(displayString)
        displayLabel.text = shown
        displayLabel.accessibilityValue = shown

        let showClearEntry = (!enteringNewNumber && displayString != "0") || hasError
        clearKeyButton.updateTitle(showClearEntry ? "C" : "AC")
        clearKeyButton.accessibilityLabel = showClearEntry ? "Effacer la saisie" : "Tout effacer"
    }

    private func updateOperatorHighlight(active: CalcOp?) {
        for (op, button) in operatorButtons {
            button.setActiveOperator(op == active)
        }
    }

    // MARK: - Tactile Circular / Pill Key Button

    private final class CalculatorKeyButton: UIControl {
        var onTap: (() -> Void)?

        private let kind: KeyKind
        private let isWideZero: Bool
        private let titleLabel = UILabel()
        private let iconView = UIImageView()
        private var isOperatorSelected = false

        private var restingBackground: UIColor {
            switch kind {
            case .utility:
                return UIColor(red: 0.65, green: 0.65, blue: 0.65, alpha: 1.0)
            case .digit:
                return UIColor(red: 0.20, green: 0.20, blue: 0.20, alpha: 1.0)
            case .op:
                return isOperatorSelected ? .white : UIColor(red: 1.0, green: 0.624, blue: 0.039, alpha: 1.0)
            }
        }

        private var pressedBackground: UIColor {
            switch kind {
            case .utility:
                return UIColor(red: 0.85, green: 0.85, blue: 0.85, alpha: 1.0)
            case .digit:
                return UIColor(red: 0.45, green: 0.45, blue: 0.45, alpha: 1.0)
            case .op:
                return isOperatorSelected
                    ? UIColor(white: 0.88, alpha: 1.0)
                    : UIColor(red: 1.0, green: 0.80, blue: 0.50, alpha: 1.0)
            }
        }

        private var foregroundTint: UIColor {
            switch kind {
            case .utility:
                return .black
            case .digit:
                return .white
            case .op:
                return isOperatorSelected ? UIColor(red: 1.0, green: 0.624, blue: 0.039, alpha: 1.0) : .white
            }
        }

        init(title: String?, symbolName: String?, kind: KeyKind, isWideZero: Bool) {
            self.kind = kind
            self.isWideZero = isWideZero
            super.init(frame: .zero)
            isAccessibilityElement = true
            accessibilityTraits = .button
            backgroundColor = restingBackground
            clipsToBounds = true

            if let symbolName = symbolName {
                let ptSize: CGFloat = (kind == .op) ? 30 : 25
                let weight: UIImage.SymbolWeight = (kind == .op) ? .semibold : .medium
                let cfg = UIImage.SymbolConfiguration(pointSize: ptSize, weight: weight)
                iconView.image = UIImage(systemName: symbolName, withConfiguration: cfg)
                iconView.tintColor = foregroundTint
                iconView.contentMode = .center
                iconView.translatesAutoresizingMaskIntoConstraints = false
                addSubview(iconView)
                NSLayoutConstraint.activate([
                    iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
                    iconView.centerYAnchor.constraint(equalTo: centerYAnchor)
                ])
            } else {
                titleLabel.text = title
                titleLabel.font = .systemFont(ofSize: kind == .utility ? 30 : 36, weight: kind == .utility ? .medium : .regular)
                titleLabel.textColor = foregroundTint
                titleLabel.translatesAutoresizingMaskIntoConstraints = false
                addSubview(titleLabel)
                if isWideZero {
                    titleLabel.textAlignment = .left
                    NSLayoutConstraint.activate([
                        titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 30),
                        titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
                    ])
                } else {
                    titleLabel.textAlignment = .center
                    NSLayoutConstraint.activate([
                        titleLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
                        titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
                    ])
                }
            }

            addTarget(self, action: #selector(touchDown), for: [.touchDown, .touchDragEnter])
            addTarget(self, action: #selector(touchUpInside), for: .touchUpInside)
            addTarget(self, action: #selector(touchCancelled), for: [.touchDragExit, .touchCancel])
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

        func updateTitle(_ newTitle: String) {
            titleLabel.text = newTitle
        }

        func setActiveOperator(_ active: Bool) {
            guard isOperatorSelected != active else { return }
            isOperatorSelected = active
            let duration = UIAccessibility.isReduceMotionEnabled ? 0.0 : 0.16
            UIView.animate(withDuration: duration) {
                self.backgroundColor = self.restingBackground
                self.iconView.tintColor = self.foregroundTint
                self.titleLabel.textColor = self.foregroundTint
            }
        }

        @objc private func touchDown() {
            backgroundColor = pressedBackground
        }

        @objc private func touchUpInside() {
            onTap?()
            animateRelease()
        }

        @objc private func touchCancelled() {
            animateRelease()
        }

        private func animateRelease() {
            let duration = UIAccessibility.isReduceMotionEnabled ? 0.0 : 0.18
            UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                self.backgroundColor = self.restingBackground
            }
        }
    }
}

// MARK: - Context Menu Copy Support (Apple HIG Standard Edit Action)

extension AppleCalculatorViewController_V37: UIContextMenuInteractionDelegate {
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            let copyAction = UIAction(title: "Copier", image: UIImage(systemName: "doc.on.doc")) { _ in
                UIPasteboard.general.string = self?.displayLabel.text
            }
            return UIMenu(title: "", children: [copyAction])
        }
    }
}
