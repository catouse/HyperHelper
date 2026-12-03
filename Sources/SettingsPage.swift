import AppKit

enum SettingsPage: String, CaseIterable {
    case general, chords, input

    var itemID: NSToolbarItem.Identifier { .init(rawValue) }

    var title: String {
        switch self {
        case .chords: L10n.text("Hyper键")
        case .input: L10n.text("输入法切换")
        case .general: L10n.text("通用")
        }
    }

    var symbol: String {
        switch self {
        case .chords: "keyboard"
        case .input: "globe"
        case .general: "gearshape"
        }
    }
}

/// The scroll view hosts one of these documents at a time.
final class SettingsPane: NSView {
    override var isFlipped: Bool { true }
    let body = NSStackView()
    var scrollOrigin = NSPoint.zero

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        body.orientation = .vertical
        body.alignment = .leading
        body.spacing = 8
        body.translatesAutoresizingMaskIntoConstraints = false
        addSubview(body)
        NSLayoutConstraint.activate([
            body.topAnchor.constraint(equalTo: topAnchor, constant: 20),
            body.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -22),
            body.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 28),
            body.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -28)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func addRow(_ view: NSView) {
        body.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
    }
}
