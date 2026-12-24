import UIKit

/// Builds weighted keyboard rows only after every constrained view shares the
/// row as an ancestor. In particular, an inset spacer must not be constrained
/// against the first key before that key has entered the hierarchy.
@MainActor
enum KeyboardRowLayout {
    struct Item {
        let view: UIView
        let units: CGFloat
        var canCollapse = false
    }

    static func makeRow(_ items: [Item], insetUnits: CGFloat = 0,
                        spacing: CGFloat = 5) -> UIStackView {
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = spacing
        row.alignment = .fill
        guard let first = items.first, first.units.isFinite, first.units > 0,
              items.allSatisfy({ $0.units.isFinite && $0.units > 0 }),
              insetUnits.isFinite, insetUnits >= 0 else { return row }

        let leading = insetUnits > 0 ? UIView() : nil
        let trailing = insetUnits > 0 ? UIView() : nil
        var views: [UIView] = []
        if let leading { views.append(leading) }
        views.append(contentsOf: items.map(\.view))
        if let trailing { views.append(trailing) }
        for view in views {
            view.translatesAutoresizingMaskIntoConstraints = false
            row.addArrangedSubview(view)
        }

        var constraints: [NSLayoutConstraint] = []
        for item in items.dropFirst() {
            let width = item.view.widthAnchor.constraint(equalTo: first.view.widthAnchor,
                                                          multiplier: item.units / first.units)
            if item.canCollapse { width.priority = .init(999) }
            constraints.append(width)
        }
        for spacer in [leading, trailing].compactMap({ $0 }) {
            constraints.append(spacer.widthAnchor.constraint(equalTo: first.view.widthAnchor,
                                                             multiplier: insetUnits / first.units))
        }
        NSLayoutConstraint.activate(constraints)
        return row
    }
}
