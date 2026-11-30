//
//  PlaybackSpeedSheet_V40.swift
//  unusable_app
//
//  V40: Menu « appui long » façon TikTok / Instagram :
//  vitesse personnalisée (préréglages + curseur 0,25× → 3×) et options rapides.
//

import UIKit

final class PlaybackSpeedSheetViewController: UIViewController {

    struct Option {
        let title: String
        let symbol: String
        /// `nil` = simple action ; sinon interrupteur.
        let toggleState: Bool?
        let destructive: Bool
        let handler: (Bool) -> Void

        init(title: String, symbol: String, toggleState: Bool? = nil, destructive: Bool = false, handler: @escaping (Bool) -> Void) {
            self.title = title
            self.symbol = symbol
            self.toggleState = toggleState
            self.destructive = destructive
            self.handler = handler
        }
    }

    static let presets: [Float] = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0]

    var currentRate: Float = 1.0
    var sheetTitle: String = "Vitesse de lecture"
    var onRateChange: ((Float) -> Void)?
    var options: [Option] = []
    var onDismiss: (() -> Void)?

    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private let rateLabel = UILabel()
    private let slider = UISlider()
    private var presetButtons: [(Float, UIButton)] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        overrideUserInterfaceStyle = .dark
        if #available(iOS 15.0, *) {
            sheetPresentationController?.detents = [.medium(), .large()]
            sheetPresentationController?.prefersGrabberVisible = true
            sheetPresentationController?.preferredCornerRadius = 24
            sheetPresentationController?.prefersScrollingExpandsWhenScrolledToEdge = false
        }
        buildUI()
        refreshRateUI(animated: false)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        onDismiss?()
    }

    private func buildUI() {
        let accent = ThemeManager.shared.accentColor

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        view.addSubview(scrollView)

        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 14
        scrollView.addSubview(stack)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 26),
            stack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -28)
        ])

        // Header : titre + valeur courante
        let title = UILabel()
        title.text = sheetTitle
        title.font = .systemFont(ofSize: 17, weight: .semibold)
        title.textColor = .secondaryLabel

        rateLabel.font = .monospacedDigitSystemFont(ofSize: 34, weight: .bold)
        rateLabel.textColor = .label
        rateLabel.textAlignment = .right

        let header = UIStackView(arrangedSubviews: [title, rateLabel])
        header.axis = .horizontal
        header.alignment = .lastBaseline
        stack.addArrangedSubview(header)

        // Curseur personnalisé
        slider.minimumValue = 0.25
        slider.maximumValue = 3.0
        slider.minimumTrackTintColor = accent
        slider.minimumValueImage = UIImage(systemName: "tortoise.fill")
        slider.maximumValueImage = UIImage(systemName: "hare.fill")
        slider.tintColor = .secondaryLabel
        slider.addTarget(self, action: #selector(onSliderChanged), for: .valueChanged)
        slider.addTarget(self, action: #selector(onSliderReleased), for: [.touchUpInside, .touchUpOutside])
        stack.addArrangedSubview(slider)

        // Préréglages
        let presetScroll = UIScrollView()
        presetScroll.showsHorizontalScrollIndicator = false
        presetScroll.translatesAutoresizingMaskIntoConstraints = false
        presetScroll.heightAnchor.constraint(equalToConstant: 38).isActive = true
        let presetStack = UIStackView()
        presetStack.axis = .horizontal
        presetStack.spacing = 8
        presetStack.translatesAutoresizingMaskIntoConstraints = false
        presetScroll.addSubview(presetStack)
        NSLayoutConstraint.activate([
            presetStack.topAnchor.constraint(equalTo: presetScroll.contentLayoutGuide.topAnchor),
            presetStack.bottomAnchor.constraint(equalTo: presetScroll.contentLayoutGuide.bottomAnchor),
            presetStack.leadingAnchor.constraint(equalTo: presetScroll.contentLayoutGuide.leadingAnchor),
            presetStack.trailingAnchor.constraint(equalTo: presetScroll.contentLayoutGuide.trailingAnchor),
            presetStack.heightAnchor.constraint(equalTo: presetScroll.frameLayoutGuide.heightAnchor)
        ])
        for r in Self.presets {
            var cfg = UIButton.Configuration.filled()
            cfg.title = Self.format(r)
            cfg.cornerStyle = .capsule
            cfg.buttonSize = .small
            let b = UIButton(configuration: cfg, primaryAction: UIAction { [weak self] _ in
                self?.applyRate(r, haptic: true)
            })
            presetButtons.append((r, b))
            presetStack.addArrangedSubview(b)
        }
        stack.addArrangedSubview(presetScroll)

        let hint = UILabel()
        hint.text = "Astuce : maintenez le côté gauche ou droit de la vidéo pour passer en 2×, puis glissez vers le bas pour verrouiller."
        hint.font = .preferredFont(forTextStyle: .footnote)
        hint.textColor = .tertiaryLabel
        hint.numberOfLines = 0
        stack.addArrangedSubview(hint)

        guard !options.isEmpty else { return }

        let card = UIStackView()
        card.axis = .vertical
        card.spacing = 0
        card.backgroundColor = .secondarySystemGroupedBackground
        card.layer.cornerRadius = 14
        card.layer.cornerCurve = .continuous
        card.clipsToBounds = true
        stack.setCustomSpacing(20, after: hint)
        stack.addArrangedSubview(card)

        for (i, opt) in options.enumerated() {
            card.addArrangedSubview(makeRow(opt))
            if i < options.count - 1 {
                let sep = UIView()
                sep.backgroundColor = .separator
                sep.translatesAutoresizingMaskIntoConstraints = false
                sep.heightAnchor.constraint(equalToConstant: 1.0 / UIScreen.main.scale).isActive = true
                card.addArrangedSubview(sep)
            }
        }
    }

    private func makeRow(_ opt: Option) -> UIView {
        let row = UIControl()
        row.translatesAutoresizingMaskIntoConstraints = false
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 50).isActive = true

        let icon = UIImageView(image: UIImage(systemName: opt.symbol))
        icon.tintColor = opt.destructive ? .systemRed : ThemeManager.shared.accentColor
        icon.contentMode = .scaleAspectFit
        icon.translatesAutoresizingMaskIntoConstraints = false

        let label = UILabel()
        label.text = opt.title
        label.font = .preferredFont(forTextStyle: .body)
        label.textColor = opt.destructive ? .systemRed : .label
        label.numberOfLines = 2
        label.translatesAutoresizingMaskIntoConstraints = false

        row.addSubview(icon)
        row.addSubview(label)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 16),
            icon.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 24),
            icon.heightAnchor.constraint(equalToConstant: 24),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 12),
            label.topAnchor.constraint(equalTo: row.topAnchor, constant: 12),
            label.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -12)
        ])

        if let state = opt.toggleState {
            let sw = UISwitch()
            sw.isOn = state
            sw.onTintColor = ThemeManager.shared.accentColor
            sw.translatesAutoresizingMaskIntoConstraints = false
            sw.addAction(UIAction { [weak sw] _ in
                guard let sw = sw else { return }
                ThemeManager.shared.selectionHaptic()
                opt.handler(sw.isOn)
            }, for: .valueChanged)
            row.addSubview(sw)
            NSLayoutConstraint.activate([
                sw.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -16),
                sw.centerYAnchor.constraint(equalTo: row.centerYAnchor),
                label.trailingAnchor.constraint(lessThanOrEqualTo: sw.leadingAnchor, constant: -10)
            ])
            row.addAction(UIAction { [weak sw] _ in
                guard let sw = sw else { return }
                sw.setOn(!sw.isOn, animated: true)
                ThemeManager.shared.selectionHaptic()
                opt.handler(sw.isOn)
            }, for: .touchUpInside)
        } else {
            label.trailingAnchor.constraint(lessThanOrEqualTo: row.trailingAnchor, constant: -16).isActive = true
            row.addAction(UIAction { [weak self] _ in
                ThemeManager.shared.haptic()
                self?.dismiss(animated: true) {
                    opt.handler(true)
                }
            }, for: .touchUpInside)
        }
        return row
    }

    // MARK: - Rate

    static func format(_ r: Float) -> String {
        if abs(r - 1.0) < 0.001 { return "Normal" }
        let s = String(format: "%.2f", r)
            .replacingOccurrences(of: "\\.?0+$", with: "", options: .regularExpression)
            .replacingOccurrences(of: ".", with: ",")
        return s + "×"
    }

    static func badge(_ r: Float) -> String {
        let s = String(format: "%.2f", r)
            .replacingOccurrences(of: "\\.?0+$", with: "", options: .regularExpression)
            .replacingOccurrences(of: ".", with: ",")
        return s + "×"
    }

    private func applyRate(_ r: Float, haptic: Bool) {
        let clamped = max(0.25, min(3.0, (r * 20).rounded() / 20))
        currentRate = clamped
        if haptic { ThemeManager.shared.selectionHaptic() }
        refreshRateUI(animated: true)
        onRateChange?(clamped)
    }

    @objc private func onSliderChanged() {
        let snapped = (slider.value * 20).rounded() / 20
        if abs(snapped - currentRate) >= 0.049 {
            currentRate = snapped
            rateLabel.text = Self.badge(snapped)
            highlightPresets()
            onRateChange?(snapped)
            if Self.presets.contains(where: { abs($0 - snapped) < 0.001 }) {
                ThemeManager.shared.selectionHaptic()
            }
        }
    }

    @objc private func onSliderReleased() {
        applyRate(slider.value, haptic: false)
    }

    private func refreshRateUI(animated: Bool) {
        rateLabel.text = Self.badge(currentRate)
        slider.setValue(currentRate, animated: animated)
        highlightPresets()
    }

    private func highlightPresets() {
        let accent = ThemeManager.shared.accentColor
        for (r, b) in presetButtons {
            var cfg = b.configuration ?? .filled()
            let selected = abs(r - currentRate) < 0.001
            cfg.baseBackgroundColor = selected ? accent : UIColor.tertiarySystemFill
            cfg.baseForegroundColor = selected ? .white : .label
            b.configuration = cfg
        }
    }
}

/// Petite pastille « 2× ▸▸ » affichée pendant l'accélération.
final class SpeedBoostPillView: UIView {
    private let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let icon = UIImageView()
    private let label = UILabel()
    private let lockIcon = UIImageView()

    var onTapWhenLocked: (() -> Void)?
    private(set) var isLocked = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        alpha = 0
        layer.cornerRadius = 17
        clipsToBounds = true
        isUserInteractionEnabled = true

        blur.translatesAutoresizingMaskIntoConstraints = false
        addSubview(blur)

        icon.image = UIImage(systemName: "forward.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold))
        icon.tintColor = .white
        label.font = .systemFont(ofSize: 14, weight: .bold)
        label.textColor = .white
        lockIcon.image = UIImage(systemName: "lock.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold))
        lockIcon.tintColor = .white
        lockIcon.isHidden = true

        let row = UIStackView(arrangedSubviews: [label, icon, lockIcon])
        row.axis = .horizontal
        row.spacing = 6
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        NSLayoutConstraint.activate([
            blur.topAnchor.constraint(equalTo: topAnchor),
            blur.bottomAnchor.constraint(equalTo: bottomAnchor),
            blur.leadingAnchor.constraint(equalTo: leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: trailingAnchor),
            heightAnchor.constraint(equalToConstant: 34),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14)
        ])

        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(onTap)))
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(rate: Float, locked: Bool, hintSwipe: Bool) {
        isLocked = locked
        icon.image = UIImage(systemName: "forward.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold))
        lockIcon.isHidden = !locked
        if locked {
            label.text = "\(PlaybackSpeedSheetViewController.badge(rate)) verrouillé · toucher pour annuler"
        } else if hintSwipe {
            label.text = "\(PlaybackSpeedSheetViewController.badge(rate)) · glisser ↓ pour verrouiller"
        } else {
            label.text = PlaybackSpeedSheetViewController.badge(rate)
        }
        icon.isHidden = locked
        UIView.animate(withDuration: 0.18) { self.alpha = 1 }
    }

    /// V41 : texte libre (ex. « 2× bloqué · glisse ↓ pour revenir à 1× »).
    func showText(_ text: String, symbol: String?, locked: Bool) {
        isLocked = locked
        label.text = text
        lockIcon.isHidden = !locked
        if let symbol = symbol {
            icon.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold))
            icon.isHidden = false
        } else {
            icon.isHidden = true
        }
        UIView.animate(withDuration: 0.18) { self.alpha = 1 }
    }

    /// Version réduite (ex. « 2× 🔒 ») après quelques secondes.
    func compact(rate: Float) {
        guard isLocked else { return }
        label.text = PlaybackSpeedSheetViewController.badge(rate)
        icon.isHidden = true
        lockIcon.isHidden = false
    }

    func hide() {
        isLocked = false
        UIView.animate(withDuration: 0.2) { self.alpha = 0 }
    }

    @objc private func onTap() {
        if isLocked { onTapWhenLocked?() }
    }
}
