import UIKit
import Darwin

@main
final class KeyboardRowLayoutSmokeApp: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        window = UIWindow(frame: UIScreen.main.bounds)
        window?.rootViewController = KeyboardRowLayoutSmokeViewController()
        window?.makeKeyAndVisible()
        return true
    }
}

@MainActor
private final class KeyboardRowLayoutSmokeViewController: UIViewController {
    private var started = false
    private var checks: [String] = []
    private var geometry: [[String: Any]] = []
    private struct Failure: Error { let message: String }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !started else { return }
        started = true
        do {
            try runChecks()
            finish(passed: true)
        } catch {
            finish(passed: false, error: String(describing: error))
        }
    }

    private func check(_ condition: @autoclosure () -> Bool, _ label: String) throws {
        guard condition() else { throw Failure(message: label) }
        checks.append(label)
    }

    private func close(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) <= 0.5 }

    private func key(_ title: String) -> KeyboardKeyButton {
        let value = KeyboardKeyButton(frame: .zero)
        value.setTitle(title, for: .normal)
        return value
    }

    private func mount(_ row: UIStackView, width: CGFloat) -> UIView {
        let host = UIView(frame: CGRect(x: 0, y: 0, width: width, height: 54))
        view.addSubview(host)
        row.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            row.topAnchor.constraint(equalTo: host.topAnchor),
            row.bottomAnchor.constraint(equalTo: host.bottomAnchor)
        ])
        host.layoutIfNeeded()
        return host
    }

    private func verifyFilled(_ row: UIStackView, width: CGFloat, label: String) throws {
        let visible = row.arrangedSubviews.filter { !$0.isHidden }
        let actual = visible.reduce(CGFloat.zero) { $0 + $1.frame.width }
            + CGFloat(max(0, visible.count - 1)) * row.spacing
        try check(close(actual, width), label + "-fills-row")
        try check(visible.allSatisfy { $0.superview === row && close($0.frame.height, 54) },
                  label + "-common-ancestor-and-height")
    }

    private func runChecks() throws {
        let empty = KeyboardRowLayout.makeRow([])
        try check(empty.arrangedSubviews.isEmpty, "empty-row-safe")

        // This calls the real production utility with the actual key class.
        // The old ordering would abort inside NSLayoutConstraint activation
        // before this call returned, as on the user's keyboard startup path.
        for width in [CGFloat(320), 390, 430, 812] {
            let buttons = Array("asdfghjkl").map { key(String($0)) }
            let row = KeyboardRowLayout.makeRow(buttons.map { .init(view: $0, units: 1) }, insetUnits: 0.5)
            let host = mount(row, width: width)
            try check(row.arrangedSubviews.count == 11, "inset-\(Int(width))-eleven-arranged-views")
            try verifyFilled(row, width: width, label: "inset-\(Int(width))")
            let expected = (width - 10 * row.spacing) / 10
            try check(buttons.allSatisfy { close($0.frame.width, expected) }, "inset-\(Int(width))-key-widths")
            try check(close(row.arrangedSubviews.first!.frame.width, expected * 0.5)
                      && close(row.arrangedSubviews.last!.frame.width, expected * 0.5),
                      "inset-\(Int(width))-symmetric-leading-trailing")
            geometry.append(["case": "inset", "width": Double(width), "keyWidth": Double(buttons[0].frame.width),
                             "leading": Double(row.arrangedSubviews.first!.frame.width),
                             "trailing": Double(row.arrangedSubviews.last!.frame.width)])
            host.removeFromSuperview()
        }

        let weighted = [key("123"), key("🌐"), key(","), key("space"), key("."), key("↩")]
        let units: [CGFloat] = [1.2, 0.9, 0.8, 3.5, 0.8, 1.65]
        let row = KeyboardRowLayout.makeRow(weighted.enumerated().map {
            .init(view: $0.element, units: units[$0.offset], canCollapse: $0.offset == 1)
        })
        let host = mount(row, width: 390)
        try verifyFilled(row, width: 390, label: "weighted-visible-globe")
        // UIKit integralizes view edges to display pixels. Compare the
        // independent point-width expectation, rather than a ratio between
        // two separately rounded frames.
        let expectedUnit = (CGFloat(390) - CGFloat(weighted.count - 1) * row.spacing) / units.reduce(0, +)
        try check(weighted.enumerated().allSatisfy { close($0.element.frame.width, units[$0.offset] * expectedUnit) },
                  "weighted-point-widths")
        geometry.append(["case": "weighted-visible", "widths": weighted.map { Double($0.frame.width) },
                         "expectedWidths": units.map { Double($0 * expectedUnit) }])
        let globeConstraint = row.constraints.first {
            $0.firstItem as? UIView === weighted[1] && $0.firstAttribute == .width && $0.secondItem != nil
        }
        try check(globeConstraint?.priority.rawValue == 999, "globe-width-can-collapse")
        weighted[1].isHidden = true
        host.setNeedsLayout(); host.layoutIfNeeded()
        try verifyFilled(row, width: 390, label: "weighted-hidden-globe")
        try check(close(weighted[1].frame.width, 0), "hidden-globe-zero-width")
        weighted[1].isHidden = false
        host.setNeedsLayout(); host.layoutIfNeeded()
        try verifyFilled(row, width: 390, label: "weighted-restored-globe")
        try check(weighted[1].frame.width > 0, "restored-globe-positive-width")
        host.removeFromSuperview()

        let outer = UIStackView()
        outer.axis = .vertical
        outer.spacing = 6
        outer.distribution = .fillEqually
        outer.frame = CGRect(x: 0, y: 0, width: 390, height: 4 * 54 + 3 * 6)
        view.addSubview(outer)
        for (index, letters) in ["qwertyuiop", "asdfghjkl", "zxcvbnm", "123456"].enumerated() {
            let values = letters.map { KeyboardRowLayout.Item(view: key(String($0)), units: 1) }
            outer.addArrangedSubview(KeyboardRowLayout.makeRow(values, insetUnits: index == 1 ? 0.5 : 0))
        }
        outer.layoutIfNeeded()
        try check(outer.arrangedSubviews.count == 4, "four-production-rows-created")
        for (index, value) in outer.arrangedSubviews.enumerated() {
            try verifyFilled(value as! UIStackView, width: 390, label: "multi-row-\(index)")
        }
        outer.removeFromSuperview()
    }

    private func finish(passed: Bool, error: String? = nil) {
        var result: [String: Any] = ["passed": passed, "checks": checks, "checksPassed": checks.count,
                                   "geometry": geometry, "runtime": UIDevice.current.systemVersion,
                                   "actualUIKitExecution": true, "phoneRuntimeValidated": false]
        if let error { result["error"] = error }
        do {
            let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("row-layout-result.json")
            try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]).write(to: url)
        } catch { print("HARNESS_RESULT_WRITE_FAILED"); exit(2) }
        print(passed ? "KEYBOARD_ROW_LAYOUT_PASS \(checks.count)" : "KEYBOARD_ROW_LAYOUT_FAIL \(error ?? "unknown")")
        fflush(stdout)
        exit(passed ? 0 : 1)
    }
}
