import SwiftUI
import UIKit

/// A native pager animates both tap-driven changes and interactive swipes. SwiftUI's page-style
/// TabView does not consistently animate a programmatic selection change on all supported OSes.
struct AnimatedReaderPager<Content: View>: UIViewControllerRepresentable {
    @Binding var selection: Int
    let count: Int
    let identity: AnyHashable
    let animateChanges: Bool
    var tapMode: ReaderTapMode = .balanced
    var transitionStyle: ReaderPageTransitionStyle = .slide
    var tapCancelToken: Int = 0
    var contentVersion: AnyHashable? = nil
    let onTap: (ReaderPageTapRegion) -> Void
    var onBoundarySwipe: ((Bool) -> Void)? = nil
    @ViewBuilder let page: (Int) -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeUIViewController(context: Context) -> ReaderPagerController {
        let controller = ReaderPagerController()
        updateUIViewController(controller, context: context)
        return controller
    }

    func updateUIViewController(_ controller: ReaderPagerController, context: Context) {
        controller.configure(count: count, selection: selection, identity: identity,
                             animateChanges: animateChanges,
                             reduceMotion: reduceMotion, tapMode: tapMode, transitionStyle: transitionStyle,
                             tapCancelToken: tapCancelToken,
                             contentVersion: contentVersion,
                             page: { AnyView(page($0)) }, onSelection: { selection = $0 },
                             onTap: onTap, onBoundarySwipe: onBoundarySwipe)
    }

    static func dismantleUIViewController(_ controller: ReaderPagerController, coordinator: ()) {
        controller.invalidate()
    }
}

@MainActor
final class ReaderPagerController: UIViewController, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
    /// Tests can hold an actual controller transition open to exercise rapid taps and stale callbacks.
    typealias TransitionDriver = (UIPageViewController, UIViewController,
                                 UIPageViewController.NavigationDirection, Bool,
                                 @escaping (Bool) -> Void) -> Void

    private let transitionDriver: TransitionDriver?
    private(set) var pager: UIPageViewController?
    private(set) var visibleIndex: Int?
    private var isProgrammaticTransition = false
    var isTransitioning: Bool { isProgrammaticTransition || nativeGestureRequest != nil }
    private var pageCount = 0
    private var identity: AnyHashable?
    private var generation = UUID()
    private var transitionID = UUID()
    private var requestedSelection = 0
    private var animateChanges = false
    private var reduceMotion = false
    private var tapMode: ReaderTapMode = .balanced
    private var transitionStyle: ReaderPageTransitionStyle = .slide
    private var nativeGestureRequest: Int?
    private var boundaryGestureStart: (index: Int, generation: UUID)?
    private var pages: [Int: ReaderHostedPageController] = [:]
    private var makePage: (Int) -> AnyView = { _ in AnyView(EmptyView()) }
    private var onSelection: (Int) -> Void = { _ in }
    private var onTap: (ReaderPageTapRegion) -> Void = { _ in }
    private var onBoundarySwipe: ((Bool) -> Void)?
    private var tapRecognizer: UITapGestureRecognizer?
    private var lastTapCancelToken: Int = 0
    private var lastContentVersion: AnyHashable?

    init(transitionDriver: TransitionDriver? = nil) {
        self.transitionDriver = transitionDriver
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { return nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.clipsToBounds = true
    }

    func configure(count: Int, selection: Int, identity: AnyHashable,
                   animateChanges: Bool, reduceMotion: Bool = false, tapMode: ReaderTapMode = .balanced,
                   transitionStyle: ReaderPageTransitionStyle = .slide,
                   tapCancelToken: Int = 0,
                   contentVersion: AnyHashable? = nil,
                   page: @escaping (Int) -> AnyView, onSelection: @escaping (Int) -> Void,
                   onTap: @escaping (ReaderPageTapRegion) -> Void = { _ in },
                   onBoundarySwipe: ((Bool) -> Void)? = nil) {
        loadViewIfNeeded()
        if tapCancelToken != lastTapCancelToken {
            lastTapCancelToken = tapCancelToken
            cancelPendingTap()
        }
        self.makePage = page
        self.onSelection = onSelection
        self.onTap = onTap
        self.onBoundarySwipe = onBoundarySwipe
        self.animateChanges = animateChanges
        self.reduceMotion = reduceMotion
        self.tapMode = tapMode
        let styleChanged = self.transitionStyle != transitionStyle
        self.transitionStyle = transitionStyle
        let count = max(0, count)
        let target = min(max(0, selection), max(0, count - 1))
        requestedSelection = target
        if self.identity != identity || pageCount != count || pager == nil || styleChanged {
            self.identity = identity
            self.lastContentVersion = contentVersion
            pageCount = count
            replacePager(selection: target)
            return
        }
        // Only rebuild hosted SwiftUI page views when page-visual inputs actually changed
        // (avoids redundant TextKit measurement on HUD toggles / unrelated state changes).
        let shouldRefreshPages = (contentVersion == nil) || (contentVersion != lastContentVersion)
        if shouldRefreshPages {
            lastContentVersion = contentVersion
            for (index, controller) in pages { controller.rootView = AnyView(page(index).ignoresSafeArea()) }
        }
        if !animateChanges && isTransitioning {
            // A restoration must immediately replace an in-flight transition, even if its target
            // happens to equal the old visible page. Its completion cannot write into the new view.
            replacePager(selection: target)
        } else {
            drainRequestedSelection()
        }
    }

    func invalidate() {
        generation = UUID()
        transitionID = UUID()
        isProgrammaticTransition = false
        nativeGestureRequest = nil
        boundaryGestureStart = nil
        lastContentVersion = nil
        makePage = { _ in AnyView(EmptyView()) }
        pages.removeAll()
        if let tapRecognizer {
            view.removeGestureRecognizer(tapRecognizer)
            self.tapRecognizer = nil
        }
        if let previous = pager {
            for gr in previous.gestureRecognizers {
                if let pan = gr as? UIPanGestureRecognizer {
                    pan.removeTarget(self, action: #selector(didPan(_:)))
                }
            }
            if let scroll = previous.view.subviews.compactMap({ $0 as? UIScrollView }).first {
                scroll.panGestureRecognizer.removeTarget(self, action: #selector(didPan(_:)))
            }
            previous.delegate = nil
            previous.dataSource = nil
            previous.willMove(toParent: nil)
            previous.view.removeFromSuperview()
            previous.removeFromParent()
            pager = nil
        }
        onSelection = { _ in }
        onTap = { _ in }
        onBoundarySwipe = nil
    }

    private func cancelPendingTap() {
        guard let tap = tapRecognizer else { return }
        tap.isEnabled = false
        tap.isEnabled = true
    }

    private func replacePager(selection: Int) {
        generation = UUID()
        transitionID = UUID()
        isProgrammaticTransition = false
        nativeGestureRequest = nil
        boundaryGestureStart = nil
        pages.removeAll()
        if let tapRecognizer { view.removeGestureRecognizer(tapRecognizer) }
        if let previous = pager {
            previous.delegate = nil
            previous.dataSource = nil
            previous.willMove(toParent: nil)
            previous.view.removeFromSuperview()
            previous.removeFromParent()
        }
        let uiStyle: UIPageViewController.TransitionStyle = (transitionStyle == .pageCurl) ? .pageCurl : .scroll
        let next = UIPageViewController(transitionStyle: uiStyle, navigationOrientation: .horizontal)
        next.delegate = self
        next.dataSource = self
        addChild(next)
        view.addSubview(next.view)
        next.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            next.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            next.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            next.view.topAnchor.constraint(equalTo: view.topAnchor),
            next.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        next.didMove(toParent: self)
        next.view.backgroundColor = .clear
        pager = next
        visibleIndex = pageCount > 0 ? selection : nil
        if let page = controller(at: selection) {
            // Initial display, chapter changes, and fold/resize restorations never slide away.
            next.setViewControllers([page], direction: .forward, animated: false)
        }
        let tap = UITapGestureRecognizer(target: self, action: #selector(didTap(_:)))
        tap.cancelsTouchesInView = false
        if uiStyle == .pageCurl {
            // Disable UIPageViewController's built-in edge tap recognizers so our custom tapMode / HUD / Auto-Read tap handler is authoritative
            for gr in next.gestureRecognizers {
                if gr is UITapGestureRecognizer {
                    gr.isEnabled = false
                } else if let pan = gr as? UIPanGestureRecognizer {
                    tap.require(toFail: pan)
                    pan.addTarget(self, action: #selector(didPan(_:)))
                }
            }
        } else if let scroll = next.view.subviews.compactMap({ $0 as? UIScrollView }).first {
            // A tap must wait for the native pan to fail; a transparent SwiftUI overlay would
            // intercept the touches and prevent interactive dragging entirely.
            tap.require(toFail: scroll.panGestureRecognizer)
            scroll.panGestureRecognizer.addTarget(self, action: #selector(didPan(_:)))
        }
        view.addGestureRecognizer(tap)
        tapRecognizer = tap
    }

    private func activePanGesture(in pager: UIPageViewController) -> UIPanGestureRecognizer? {
        if let scrollPan = pager.view.subviews.compactMap({ $0 as? UIScrollView }).first?.panGestureRecognizer {
            return scrollPan
        }
        return pager.gestureRecognizers.compactMap { $0 as? UIPanGestureRecognizer }.first
    }

    private func controller(at index: Int) -> ReaderHostedPageController? {
        guard (0..<pageCount).contains(index) else { return nil }
        if let existing = pages[index] { return existing }
        let controller = ReaderHostedPageController(index: index, generation: generation, rootView: makePage(index))
        pages[index] = controller
        return controller
    }

    private func drainRequestedSelection() {
        guard !isProgrammaticTransition, nativeGestureRequest == nil, let visibleIndex, visibleIndex != requestedSelection,
              let pager, let target = controller(at: requestedSelection) else { return }
        let targetIndex = requestedSelection
        let direction: UIPageViewController.NavigationDirection = targetIndex > visibleIndex ? .forward : .reverse
        let generation = self.generation
        let transition = UUID()
        transitionID = transition
        isProgrammaticTransition = true
        // A native drag must not interrupt a programmatic slide and finish outside its
        // completion token. Keep the root tap active so rapid taps can still queue a target.
        let pan = activePanGesture(in: pager)
        pan?.isEnabled = false
        let completion: (Bool) -> Void = { [weak self] _ in
            guard let self, self.generation == generation, self.transitionID == transition else { return }
            self.visibleIndex = (pager.viewControllers?.first as? ReaderHostedPageController)?.index ?? targetIndex
            self.isProgrammaticTransition = false
            pan?.isEnabled = true
            self.prunePages()
            // Programmatic changes already came from the binding. Publishing them again could
            // reset a newer tap or a speech paragraph that advanced during the animation.
            self.drainRequestedSelection()
        }
        let shouldAnimate = animateChanges && transitionStyle != .none
        if let transitionDriver {
            transitionDriver(pager, target, direction, shouldAnimate && !reduceMotion, completion)
        } else {
            if shouldAnimate {
                // UIKit `.pageCurl` can drop `setViewControllers` completion if interrupted by
                // backgrounding or sheet presentation. Arm a timeout watchdog so gestures never lock up.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) { [weak self] in
                    guard let self, self.generation == generation,
                          self.transitionID == transition, self.isProgrammaticTransition else { return }
                    completion(false)
                }
            }
            if shouldAnimate && reduceMotion {
                UIView.transition(with: pager.view, duration: 0.16,
                                  options: [.transitionCrossDissolve, .allowAnimatedContent, .beginFromCurrentState],
                                  animations: { pager.setViewControllers([target], direction: direction, animated: false) },
                                  completion: completion)
            } else {
                pager.setViewControllers([target], direction: direction, animated: shouldAnimate, completion: completion)
            }
        }
    }

    private func prunePages() {
        guard let visibleIndex else { pages.removeAll(); return }
        pages = pages.filter { abs($0.key - visibleIndex) <= 1 || $0.key == requestedSelection }
    }

    func pageViewController(_ pageViewController: UIPageViewController,
                            viewControllerBefore viewController: UIViewController) -> UIViewController? {
        guard pageViewController === pager, let page = viewController as? ReaderHostedPageController,
              page.generation == generation else { return nil }
        return controller(at: page.index - 1)
    }

    func pageViewController(_ pageViewController: UIPageViewController,
                            viewControllerAfter viewController: UIViewController) -> UIViewController? {
        guard pageViewController === pager, let page = viewController as? ReaderHostedPageController,
              page.generation == generation else { return nil }
        return controller(at: page.index + 1)
    }

    func pageViewController(_ pageViewController: UIPageViewController,
                            willTransitionTo pendingViewControllers: [UIViewController]) {
        guard pageViewController === pager, !isProgrammaticTransition else { return }
        if nativeGestureRequest == nil {
            nativeGestureRequest = requestedSelection
        }
    }

    func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool,
                            previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
        guard pageViewController === pager, !isProgrammaticTransition else { return }
        let gestureRequest = nativeGestureRequest
        nativeGestureRequest = nil
        if completed, let current = pageViewController.viewControllers?.first as? ReaderHostedPageController,
           current.generation == generation {
            visibleIndex = current.index
            if gestureRequest == nil || requestedSelection == gestureRequest {
                requestedSelection = current.index
                onSelection(current.index)
            }
        }
        prunePages()
        drainRequestedSelection()
    }

    @objc private func didTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended, pageCount > 0, view.bounds.width > 0 else { return }
        handleTap(at: recognizer.location(in: view).x / view.bounds.width)
    }

    func handleTap(at fraction: CGFloat) {
        guard pageCount > 0, fraction.isFinite else { return }
        onTap(tapMode.region(at: fraction))
    }

    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        guard pageCount > 0 else { return false }
        switch direction {
        case .left, .next:
            onTap(.forward)
            UIAccessibility.post(notification: .pageScrolled, argument: nil)
            return true
        case .right, .previous:
            onTap(.backward)
            UIAccessibility.post(notification: .pageScrolled, argument: nil)
            return true
        default:
            return false
        }
    }

    @objc private func didPan(_ recognizer: UIPanGestureRecognizer) {
        switch recognizer.state {
        case .began:
            if let visibleIndex, visibleIndex == 0 || visibleIndex == pageCount - 1 {
                boundaryGestureStart = (visibleIndex, generation)
            } else { boundaryGestureStart = nil }
        case .ended, .cancelled, .failed:
            let start = boundaryGestureStart
            boundaryGestureStart = nil
            if nativeGestureRequest != nil {
                let currentGen = generation
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { [weak self] in
                    guard let self, self.generation == currentGen,
                          !self.isProgrammaticTransition, self.nativeGestureRequest != nil,
                          recognizer.state == .possible else { return }
                    self.nativeGestureRequest = nil
                    if let current = self.pager?.viewControllers?.first as? ReaderHostedPageController,
                       current.generation == currentGen {
                        self.visibleIndex = current.index
                    }
                    self.drainRequestedSelection()
                }
            }
            guard let start, start.generation == generation,
                  start.index == visibleIndex, requestedSelection == visibleIndex,
                  !isProgrammaticTransition else { return }
            if recognizer.state != .ended && !(pageCount == 1 && transitionStyle == .pageCurl) {
                return
            }
            let delta = recognizer.translation(in: view)
            let velocity = recognizer.velocity(in: view)
            let distanceThreshold = min(64, max(36, view.bounds.width * 0.10))
            let isStrongSwipe = abs(delta.x) > distanceThreshold || (abs(velocity.x) > 450 && abs(delta.x) > 24)
            guard isStrongSwipe, abs(delta.x) > abs(delta.y) else { return }
            if start.index == 0 && delta.x > 0 { onBoundarySwipe?(true) }
            else if start.index == pageCount - 1 && delta.x < 0 { onBoundarySwipe?(false) }
        default: break
        }
    }
}

@MainActor
private final class ReaderHostedPageController: UIHostingController<AnyView> {
    let index: Int
    let generation: UUID

    init(index: Int, generation: UUID, rootView: AnyView) {
        self.index = index
        self.generation = generation
        super.init(rootView: AnyView(rootView.ignoresSafeArea()))
        if #available(iOS 16.4, *) { safeAreaRegions = [] }
        view.backgroundColor = .clear
    }

    @objc required dynamic init?(coder aDecoder: NSCoder) { return nil }
}
