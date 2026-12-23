#if canImport(UIKit)
import UIKit

/// A round speed limit sign: black on white in a red ring. Hidden when the limit is not known.
final class SpeedLimitSign: UIView {
    private let label = UILabel()

    var limit: Measurement<UnitSpeed>? {
        didSet {
            guard let limit, limit.value.isFinite else { isHidden = true; return }
            isHidden = false
            label.text = String(Int(limit.value.rounded()))
            accessibilityLabel = "Speed limit \(label.text!) \(limit.unit == .milesPerHour ? "miles" : "kilometres") per hour"
        }
    }

    init() {
        super.init(frame: .zero)
        isHidden = true
        isAccessibilityElement = true
        backgroundColor = .white
        layer.cornerRadius = 30
        layer.borderWidth = 6
        layer.borderColor = UIColor(red: 0.80, green: 0.06, blue: 0.10, alpha: 1).cgColor
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.25
        layer.shadowRadius = 4
        layer.shadowOffset = CGSize(width: 0, height: 1)
        label.font = .systemFont(ofSize: 25, weight: .bold)
        label.textColor = .black
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 60),
            heightAnchor.constraint(equalToConstant: 60),
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.widthAnchor.constraint(lessThanOrEqualToConstant: 42),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
#endif
