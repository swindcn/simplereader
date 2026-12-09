import SwiftUI
import UIKit

enum ReadingGestureAction: Equatable {
    case togglePlayback, nextChapter, previousChapter, returnToLibrary
}

enum ReadingGesturePolicy {
    static func isEnabled(isActive: Bool, isVoiceOverRunning: Bool) -> Bool {
        isActive && !isVoiceOverRunning
    }
}

enum ReadingGestureStroke {
    static func classify(_ points: [CGPoint]) -> ReadingGestureAction? {
        guard let first = points.first, let last = points.last, points.count >= 2 else { return nil }
        let forward = last.y >= first.y ? points : Array(points.reversed())
        if isZ(forward) { return .returnToLibrary }
        let dx = last.x - first.x, dy = last.y - first.y
        let length = zip(points, points.dropFirst()).reduce(CGFloat.zero) {
            $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y)
        }
        guard abs(dx) >= 72, abs(dx) > abs(dy) * 2,
              length <= hypot(dx, dy) * 1.4 else { return nil }
        return dx < 0 ? .nextChapter : .previousChapter
    }

    private static func isZ(_ points: [CGPoint]) -> Bool {
        guard let first = points.first, let last = points.last,
              last.y - first.y >= 36 else { return false }
        var peak = first, valley = first
        var upperTurn: CGPoint?, lowerTurn: CGPoint?
        for point in points.dropFirst() {
            if upperTurn == nil {
                if point.x > peak.x { peak = point }
                if peak.x - point.x >= 24 { upperTurn = peak; valley = point }
            } else if lowerTurn == nil {
                if point.x < valley.x { valley = point }
                if point.x - valley.x >= 24 { lowerTurn = valley }
            } else if point.x < valley.x - 24 { return false }
        }
        guard let upperTurn, let lowerTurn else { return false }
        let height = last.y - first.y
        return upperTurn.x - first.x >= 48
            && upperTurn.x - lowerTurn.x >= 48
            && last.x - lowerTurn.x >= 48
            && lowerTurn.y - upperTurn.y >= 28
            && abs(upperTurn.y - first.y) <= max(20, height * 0.3)
            && abs(last.y - lowerTurn.y) <= max(20, height * 0.3)
            && abs(lowerTurn.x - first.x) <= 40
            && abs(last.x - upperTurn.x) <= 40
    }
}

extension View {
    func speechRateRotor(title: String, isActive: Bool, adjust: @escaping (Bool) -> Void) -> some View {
        background(SpeechRateRotorInstaller(title: title, isActive: isActive, adjust: adjust))
    }

    func readingGestures(isActive: Bool = true, action: @escaping (ReadingGestureAction) -> Void) -> some View {
        background(ReadingGestureInstaller(isActive: isActive, action: action))
    }

    func excludingReadingGestures() -> some View {
        background(ReadingGestureExclusion())
    }
}

@MainActor
final class SpeechRateRotorController {
    private weak var host: UIView?
    private var rotor: UIAccessibilityCustomRotor?
    private var generation = UUID()
    var canAdjust: () -> Bool = { false }
    var adjust: (Bool) -> Void = { _ in }

    func install(on view: UIView, title: String) {
        if host !== view { detach(); host = view }
        if rotor == nil {
            let installedGeneration = generation
            rotor = UIAccessibilityCustomRotor(name: title) { [weak self] predicate in
                let currentItem: UIAccessibilityCustomRotorItemResult? = predicate.currentItem
                guard let self, self.generation == installedGeneration, self.canAdjust(),
                      let target = currentItem?.targetElement
                        ?? (UIAccessibility.focusedElement(using: .notificationVoiceOver) as? NSObjectProtocol)
                else { return nil }
                // VoiceOver's upward flick searches previous; downward searches next.
                self.adjust(predicate.searchDirection == .previous)
                return UIAccessibilityCustomRotorItemResult(targetElement: target,
                                                            targetRange: currentItem?.targetRange)
            }
        }
        guard let rotor else { return }
        rotor.name = title
        let existing = view.accessibilityCustomRotors ?? []
        if !existing.contains(where: { $0 === rotor }) {
            view.accessibilityCustomRotors = existing + [rotor]
        }
    }

    func detach() {
        generation = UUID()
        if let host, let rotor {
            host.accessibilityCustomRotors = host.accessibilityCustomRotors?.filter { $0 !== rotor }
        }
        host = nil
        rotor = nil
    }
}

private struct SpeechRateRotorInstaller: UIViewRepresentable {
    let title: String
    let isActive: Bool
    let adjust: (Bool) -> Void

    func makeCoordinator() -> SpeechRateRotorController { SpeechRateRotorController() }

    func makeUIView(context: Context) -> Marker {
        let view = Marker()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ view: Marker, context: Context) {
        let controller = context.coordinator
        controller.adjust = adjust
        controller.canAdjust = { [weak view] in
            guard let view, view.window != nil else { return false }
            return isActive && view.owner?.presentedViewController == nil
        }
        view.install = { [weak view, weak controller] in
            guard let view, let controller else { return }
            guard isActive, view.window != nil, let owner = view.owner else {
                controller.detach()
                return
            }
            controller.install(on: owner.view, title: title)
        }
        view.install?()
    }

    static func dismantleUIView(_ view: Marker, coordinator: SpeechRateRotorController) {
        view.install = nil
        coordinator.detach()
    }

    final class Marker: UIView {
        var install: (() -> Void)?
        var owner: UIViewController? {
            var responder: UIResponder? = next
            while let current = responder {
                if let controller = current as? UIViewController { return controller }
                responder = current.next
            }
            return nil
        }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            install?()
            if window != nil {
                DispatchQueue.main.async { [weak self] in self?.install?() }
            }
        }
    }
}

private struct ReadingGestureExclusion: UIViewRepresentable {
    func makeUIView(context: Context) -> ReadingGestureExclusionView { ReadingGestureExclusionView() }
    func updateUIView(_ view: ReadingGestureExclusionView, context: Context) {}
}

private final class ReadingGestureExclusionView: UIView {
    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

private struct ReadingGestureInstaller: UIViewRepresentable {
    let isActive: Bool
    let action: (ReadingGestureAction) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> Marker {
        let view = Marker()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        return view
    }
    func updateUIView(_ view: Marker, context: Context) {
        let coordinator = context.coordinator
        coordinator.isActive = isActive
        coordinator.action = action
        view.hierarchyChanged = { [weak coordinator, weak view] in
            if let view { coordinator?.install(from: view) }
        }
        coordinator.install(from: view)
    }
    static func dismantleUIView(_ view: Marker, coordinator: Coordinator) {
        view.hierarchyChanged = nil
        coordinator.detach()
    }

    final class Marker: UIView {
        var hierarchyChanged: (() -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            hierarchyChanged?()
            if window != nil {
                DispatchQueue.main.async { [weak self] in self?.hierarchyChanged?() }
            }
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isActive = false
        var action: ((ReadingGestureAction) -> Void)?
        private weak var marker: Marker?
        private weak var controller: UIViewController?
        private weak var host: UIView?
        private lazy var tap = UITapGestureRecognizer(target: self, action: #selector(doubleTap))
        private lazy var stroke = TwoFingerStrokeRecognizer(target: self, action: #selector(stroked))

        override init() {
            super.init()
            NotificationCenter.default.addObserver(self, selector: #selector(updateEnabled),
                name: UIAccessibility.voiceOverStatusDidChangeNotification, object: nil)
            tap.numberOfTouchesRequired = 2
            tap.numberOfTapsRequired = 2
            for recognizer in [tap, stroke] as [UIGestureRecognizer] {
                recognizer.delegate = self
                recognizer.cancelsTouchesInView = false
                recognizer.delaysTouchesBegan = false
                recognizer.delaysTouchesEnded = false
            }
        }
        deinit { NotificationCenter.default.removeObserver(self) }

        func install(from marker: Marker) {
            self.marker = marker
            guard marker.window != nil else { detach(); return }
            var responder: UIResponder? = marker
            while let current = responder, !(current is UIViewController) { responder = current.next }
            guard let owner = responder as? UIViewController else { return }
            if host !== owner.view {
                detach()
                controller = owner
                host = owner.view
                owner.view.addGestureRecognizer(tap)
                owner.view.addGestureRecognizer(stroke)
            }
            updateEnabled()
        }

        func detach() {
            host?.removeGestureRecognizer(tap)
            host?.removeGestureRecognizer(stroke)
            host = nil
            controller = nil
        }

        private var canHandle: Bool {
            ReadingGesturePolicy.isEnabled(isActive: isActive, isVoiceOverRunning: UIAccessibility.isVoiceOverRunning)
                && marker?.window != nil && controller?.presentedViewController == nil
        }

        @objc private func updateEnabled() {
            // Presentation visibility is checked per touch, so dismissing a sheet cannot leave
            // recognizers disabled after its last layout pass.
            let enabled = ReadingGesturePolicy.isEnabled(isActive: isActive,
                isVoiceOverRunning: UIAccessibility.isVoiceOverRunning) && marker?.window != nil
            if tap.isEnabled != enabled { tap.isEnabled = enabled }
            if stroke.isEnabled != enabled { stroke.isEnabled = enabled }
        }
        @objc private func doubleTap() {
            if canHandle, tap.state == .ended { action?(.togglePlayback) }
        }
        @objc private func stroked() {
            if canHandle, stroke.state == .ended, let result = stroke.result { action?(result) }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard canHandle, touch.type == .direct, let marker, let host,
                  marker.bounds.contains(touch.location(in: marker)) else { return false }
            var view = touch.view
            while let current = view {
                if current is UIControl || current is UITextView || current is UITextField { return false }
                if current === host { break }
                view = current.superview
            }
            return !isExcluded(touch, in: host)
        }

        private func isExcluded(_ touch: UITouch, in view: UIView) -> Bool {
            guard !view.isHidden, view.alpha > 0.01 else { return false }
            if view is ReadingGestureExclusionView, view.bounds.contains(touch.location(in: view)) { return true }
            return view.subviews.contains { isExcluded(touch, in: $0) }
        }
    }
}

private final class TwoFingerStrokeRecognizer: UIGestureRecognizer {
    private var fingers: [UITouch] = []
    private var origins: [CGPoint] = []
    private var points: [CGPoint] = []
    private var startedAt: TimeInterval = 0
    private(set) var result: ReadingGestureAction?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        fingers.append(contentsOf: touches)
        guard fingers.count <= 2 else { fail(); return }
        if startedAt == 0 { startedAt = touches.first?.timestamp ?? 0 }
        origins = fingers.map { $0.location(in: view) }
        if fingers.count == 2 { points = [centroid] }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard fingers.count == 2 else {
            if let finger = fingers.first, let origin = origins.first,
               hypot(finger.location(in: view).x - origin.x, finger.location(in: view).y - origin.y) > 12 { fail() }
            return
        }
        let locations = fingers.map { $0.location(in: view) }
        let relativeChange = CGPoint(x: locations[1].x - locations[0].x - (origins[1].x - origins[0].x),
                                     y: locations[1].y - locations[0].y - (origins[1].y - origins[0].y))
        guard hypot(relativeChange.x, relativeChange.y) < 50, points.count < 512,
              (touches.first?.timestamp ?? startedAt) - startedAt <= 4 else { fail(); return }
        points.append(centroid)
        if state == .possible, let start = points.first,
           hypot(centroid.x - start.x, centroid.y - start.y) >= 10 { state = .began }
        else if state == .began || state == .changed { state = .changed }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard fingers.count == 2, (touches.first?.timestamp ?? startedAt) - startedAt <= 4 else { fail(); return }
        points.append(centroid)
        result = ReadingGestureStroke.classify(points)
        if result != nil { state = .ended } else { fail() }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { fail() }
    override func reset() {
        super.reset()
        fingers.removeAll(); origins.removeAll(); points.removeAll()
        startedAt = 0; result = nil
    }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool {
        fingers.count == 2 ? false : super.canBePrevented(by: preventingGestureRecognizer)
    }
    private var centroid: CGPoint {
        let locations = fingers.map { $0.location(in: view) }
        return CGPoint(x: (locations[0].x + locations[1].x) / 2, y: (locations[0].y + locations[1].y) / 2)
    }
    private func fail() { state = state == .possible ? .failed : .cancelled }
}
