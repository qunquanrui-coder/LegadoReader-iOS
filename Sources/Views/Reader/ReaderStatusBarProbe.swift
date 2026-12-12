import SwiftUI
import UIKit

/// A status-bar preference is a request. Only reclaim the side strip once this
/// reader's own window confirms that the clock and battery have gone away.
struct ReaderStatusBarProbe: UIViewRepresentable {
    @Binding var isHidden: Bool

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        return view
    }

    func updateUIView(_ uiView: Probe, context: Context) {
        uiView.report = { [binding = $isHidden] hidden in
            if binding.wrappedValue != hidden { binding.wrappedValue = hidden }
        }
        uiView.checkStatus()
    }

    static func dismantleUIView(_ uiView: Probe, coordinator: ()) {
        uiView.report = nil
    }

    final class Probe: UIView {
        var report: ((Bool) -> Void)?
        private var pending: DispatchWorkItem?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            checkStatus()
        }

        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            checkStatus()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            checkStatus()
        }

        func checkStatus() {
            pending?.cancel()
            DispatchQueue.main.async { [weak self] in self?.sample() }
            // The status bar's animation can end after the last safe-area callback.
            let completion = DispatchWorkItem { [weak self] in self?.sample() }
            pending = completion
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: completion)
        }

        private func sample() {
            guard let manager = window?.windowScene?.statusBarManager else {
                report?(false)
                return
            }
            report?(manager.isStatusBarHidden && manager.statusBarFrame.isEmpty)
        }
    }
}
