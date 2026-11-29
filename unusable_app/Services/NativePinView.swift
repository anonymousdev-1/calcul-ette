//
//  NativePinView.swift
//  unusable_app
//
//  V28: Native replacement for SVPinView - uses UITextField with secure entry
//

import UIKit

protocol NativePinViewDelegate: AnyObject {
    func pinView(_ pinView: NativePinView, didFinishEntering pin: String)
}

final class NativePinView: UIView {
    weak var delegate: NativePinViewDelegate?
    private var digitFields: [UITextField] = []
    private let digitCount: Int
    private var stackView: UIStackView!
    
    var pin: String {
        return digitFields.compactMap { $0.text }.joined()
    }
    
    init(digitCount: Int = 6) {
        self.digitCount = digitCount
        super.init(frame: .zero)
        setup()
    }
    
    required init?(coder: NSCoder) {
        self.digitCount = 6
        super.init(coder: coder)
        setup()
    }
    
    private func setup() {
        stackView = UIStackView()
        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.axis = .horizontal
        stackView.distribution = .fillEqually
        stackView.spacing = 8
        addSubview(stackView)
        
        NSLayoutConstraint.activate([
            stackView.topAnchor.constraint(equalTo: topAnchor),
            stackView.leadingAnchor.constraint(equalTo: leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: trailingAnchor),
            stackView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        
        for i in 0..<digitCount {
            let field = UITextField()
            field.translatesAutoresizingMaskIntoConstraints = false
            field.borderStyle = .roundedRect
            field.textAlignment = .center
            field.font = .systemFont(ofSize: 24, weight: .medium)
            field.textColor = .label
            field.backgroundColor = .secondarySystemGroupedBackground
            field.isSecureTextEntry = true
            field.keyboardType = .numberPad
            field.textContentType = .oneTimeCode
            field.delegate = self
            field.tag = i
            field.addTarget(self, action: #selector(textChanged(_:)), for: .editingChanged)
            field.widthAnchor.constraint(equalToConstant: 40).isActive = true
            field.heightAnchor.constraint(equalToConstant: 50).isActive = true
            digitFields.append(field)
            stackView.addArrangedSubview(field)
        }
    }
    
    func becomeFirstResponderField() {
        digitFields.first?.becomeFirstResponder()
    }
    
    func clear() {
        digitFields.forEach { $0.text = "" }
    }
    
    @objc private func textChanged(_ field: UITextField) {
        guard let text = field.text, text.count == 1 else { return }
        
        let index = field.tag
        if index < digitCount - 1 {
            digitFields[index + 1].becomeFirstResponder()
        } else {
            field.resignFirstResponder()
            if pin.count == digitCount {
                delegate?.pinView(self, didFinishEntering: pin)
            }
        }
    }
    
    func showError() {
        digitFields.forEach { field in
            field.layer.borderColor = UIColor.systemRed.cgColor
            field.layer.borderWidth = 2
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.digitFields.forEach { field in
                field.layer.borderWidth = 0
            }
        }
    }
}

extension NativePinView: UITextFieldDelegate {
    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        guard let text = textField.text else { return true }
        let newLength = text.count + string.count - range.length
        return newLength <= 1 && (string.isEmpty || string.rangeOfCharacter(from: CharacterSet.decimalDigits) != nil)
    }
    
    func textFieldDidBeginEditing(_ textField: UITextField) {
        textField.layer.borderColor = UIColor.systemOrange.cgColor
        textField.layer.borderWidth = 2
    }
    
    func textFieldDidEndEditing(_ textField: UITextField) {
        textField.layer.borderWidth = 0
    }
}