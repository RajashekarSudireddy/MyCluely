import AppKit
import Combine
import SwiftUI

@MainActor
public final class FloatingHUDWindow: NSPanel {
    public static weak var shared: FloatingHUDWindow?
    private var hostingController: NSHostingController<FloatingHUDView>?
    private var measurementController: NSHostingController<FloatingHUDView>?
    private var subscriptions = Set<AnyCancellable>()
    private var sizeObservation: NSKeyValueObservation?
    private var appState: AppState?
    private var onGenerateAnswer: ((QAItem) -> Void)?
    private var bodyViewportHeight: CGFloat?
    private var lastAppliedAnchor: HUDAnchorPosition?
    private var isMeasuring = false
    private var measurementScheduled = false
    
    public static var current: FloatingHUDWindow? {
        if let shared = Self.shared {
            return shared
        }
        return NSApp.windows.compactMap { $0 as? FloatingHUDWindow }.first
    }

    public convenience init() {
        self.init(appState: .shared)
    }

    public init(appState: AppState, onGenerateAnswer: ((QAItem) -> Void)? = nil) {
        let width = appState.isAuthenticated && !appState.needsSessionAPIKey && appState.isPillMode
            ? Theme.pillHUDWidth : Theme.fullHUDWidth
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 120),
            styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        Self.shared = self
        self.appState = appState
        self.onGenerateAnswer = onGenerateAnswer
        
        self.titleVisibility = .hidden
        self.titlebarAppearsTransparent = true
        self.appearance = NSAppearance(named: .darkAqua)
        self.isFloatingPanel = true
        self.level = .floating
        self.collectionBehavior = appState.hudShowInAllSpaces ? [.canJoinAllSpaces, .fullScreenAuxiliary] : [.moveToActiveSpace]
        self.sharingType = appState.hudExcludeFromScreenShare ? .none : .readOnly
        self.lastAppliedAnchor = appState.hudAnchorPosition
        self.isMovableByWindowBackground = true
        self.backgroundColor = .clear
        self.isOpaque = false
        self.hasShadow = false
        self.becomesKeyOnlyIfNeeded = false
        self.isExcludedFromWindowsMenu = true
        self.isReleasedWhenClosed = false
        
        // Hide native AppKit titlebar buttons so they do not render ghost controls above HUD
        self.standardWindowButton(.closeButton)?.isHidden = true
        self.standardWindowButton(.miniaturizeButton)?.isHidden = true
        self.standardWindowButton(.zoomButton)?.isHidden = true

        let content = FloatingHUDView(appState: appState, onGenerateAnswer: onGenerateAnswer)
        let controller = NSHostingController(rootView: content)
        controller.sizingOptions = [.preferredContentSize]
        controller.safeAreaRegions = []
        hostingController = controller
        contentViewController = controller
        let measurement = NSHostingController(rootView: content)
        measurement.sizingOptions = []
        measurement.safeAreaRegions = []
        measurementController = measurement
        
        positionOnScreen()
        resizeToFitContent(animated: false)
        observeWindowBehavior(appState: appState)
        observeLayoutChanges(appState: appState)
        sizeObservation = controller.observe(\.preferredContentSize, options: [.old, .new]) { [weak self] _, change in
            guard change.newValue != change.oldValue else { return }
            Task { @MainActor in self?.scheduleMeasurement() }
        }
    }

    private func observeWindowBehavior(appState: AppState) {
        Publishers.Merge3(
            appState.$hudAnchorPosition.dropFirst().map { _ in () },
            appState.$hudShowInAllSpaces.dropFirst().map { _ in () },
            appState.$hudExcludeFromScreenShare.dropFirst().map { _ in () }
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in
            self?.syncWindowBehavior()
        }
        .store(in: &subscriptions)
    }

    private func observeLayoutChanges(appState: AppState) {
        // Explicitly omit `audioLevel` so 20 Hz RMS meter ticks never trigger NSPanel layout passes.
        let layoutPublishers: [AnyPublisher<Void, Never>] = [
            appState.$isPillMode.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            appState.$activeQA.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            appState.$liveTranscript.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            appState.$showHistory.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            appState.$history.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            appState.$permissionMessage.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            appState.$audioSource.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            appState.$answeringMode.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            appState.$aiProvider.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            appState.$apiKey.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            appState.$openAIApiKey.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            appState.$openRouterApiKey.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            appState.$isListening.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            appState.$isPaused.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            appState.authManager.$isAuthenticated.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            appState.authManager.$showGoogleSheet.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            appState.authManager.$errorMessage.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            ListeningSessionController.shared.$phase.dropFirst().map { _ in () }.eraseToAnyPublisher()
        ]
        Publishers.MergeMany(layoutPublishers)
            .sink { [weak self] _ in
                self?.scheduleMeasurement()
            }
            .store(in: &subscriptions)
    }

    private func scheduleMeasurement() {
        guard !measurementScheduled else { return }
        measurementScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.measurementScheduled = false
            self.resizeToFitContent(animated: self.isVisible)
        }
    }

    private func resizeToFitContent(animated: Bool) {
        guard !isMeasuring, let appState, let controller = hostingController,
              let measurement = measurementController else { return }
        isMeasuring = true
        defer { isMeasuring = false }
        let isSessionContent = appState.isAuthenticated && !appState.needsSessionAPIKey
        let width = isSessionContent && appState.isPillMode ? Theme.pillHUDWidth : Theme.fullHUDWidth
        let proposal = NSSize(width: width, height: .greatestFiniteMagnitude)
        if isSessionContent && !appState.isPillMode {
            // Measure the body without a scroll container. A full HUD header is
            // 22pt high with 7pt of padding above and below it.
            measurement.rootView = FloatingHUDView(appState: appState, onGenerateAnswer: onGenerateAnswer)
            let naturalSize = measurement.sizeThatFits(in: proposal)
            let viewportHeight = min(max(naturalSize.height - 36, 40), 628)
            if bodyViewportHeight != viewportHeight {
                bodyViewportHeight = viewportHeight
                controller.rootView = FloatingHUDView(
                    appState: appState,
                    onGenerateAnswer: onGenerateAnswer,
                    bodyViewportHeight: viewportHeight
                )
            }
        }
        let size = controller.sizeThatFits(in: proposal)
        updateGeometry(width: width, height: size.height, animated: animated)
        controller.view.layoutSubtreeIfNeeded()
        controller.view.displayIfNeeded()
    }
    
    public override var canBecomeKey: Bool {
        return true
    }
    
    public override var canBecomeMain: Bool {
        return false
    }
    
    private func syncWindowBehavior() {
        guard let appState else { return }
        let desiredSharing: NSWindow.SharingType = appState.hudExcludeFromScreenShare ? .none : .readOnly
        if self.sharingType != desiredSharing {
            self.sharingType = desiredSharing
        }
        let desiredBehavior: NSWindow.CollectionBehavior = appState.hudShowInAllSpaces
            ? [.canJoinAllSpaces, .fullScreenAuxiliary]
            : [.moveToActiveSpace]
        if self.collectionBehavior != desiredBehavior {
            self.collectionBehavior = desiredBehavior
        }
        if lastAppliedAnchor != appState.hudAnchorPosition {
            lastAppliedAnchor = appState.hudAnchorPosition
            if appState.hudAnchorPosition != .floatingFree {
                positionOnScreen()
            }
        }
    }

    private var targetScreen: NSScreen? {
        self.screen ?? NSScreen.main ?? NSScreen.screens.first
    }

    public func positionOnScreen() {
        guard let screen = targetScreen else { return }
        let screenRect = screen.visibleFrame
        
        let width = self.frame.width
        let height = self.frame.height
        let padding: CGFloat = 24
        
        let x: CGFloat
        switch appState?.hudAnchorPosition ?? .topRight {
        case .topRight, .floatingFree:
            x = screenRect.maxX - width - padding
        case .topCenter:
            x = screenRect.midX - (width / 2)
        }
        let y = screenRect.maxY - height - padding
        
        self.setFrame(clampedFrame(NSRect(x: x, y: y, width: width, height: height), within: screenRect), display: true)
    }
    
    public func updateHeight(_ height: CGFloat, animated: Bool = true) {
        updateGeometry(width: self.frame.width, height: height, animated: animated)
    }

    public func updateGeometry(width: CGFloat, height: CGFloat, animated: Bool = true) {
        let currentFrame = self.frame
        let targetHeight = max(52, min(height, 680))
        let targetWidth = width == Theme.pillHUDWidth ? Theme.pillHUDWidth : Theme.fullHUDWidth
        guard abs(currentFrame.height - targetHeight) > 1 || currentFrame.width != targetWidth else { return }
        
        let newX: CGFloat
        switch appState?.hudAnchorPosition ?? .topRight {
        case .topRight:
            newX = currentFrame.maxX - targetWidth
        case .topCenter:
            newX = currentFrame.midX - (targetWidth / 2)
        case .floatingFree:
            newX = currentFrame.minX
        }
        let newY = currentFrame.maxY - targetHeight
        var newFrame = NSRect(x: newX, y: newY, width: targetWidth, height: targetHeight)
        if let screenRect = targetScreen?.visibleFrame {
            newFrame = clampedFrame(newFrame, within: screenRect)
        }
        self.setFrame(newFrame, display: true, animate: animated)
    }

    private func clampedFrame(_ frame: NSRect, within visible: NSRect) -> NSRect {
        let margin: CGFloat = 8
        let minX = visible.minX + margin
        let maxX = max(minX, visible.maxX - frame.width - margin)
        let minY = visible.minY + margin
        let maxY = max(minY, visible.maxY - frame.height - margin)
        return NSRect(
            x: min(max(frame.origin.x, minX), maxX),
            y: min(max(frame.origin.y, minY), maxY),
            width: frame.width,
            height: frame.height
        )
    }
    
    public func minimizeWindow() {
        self.orderOut(nil)
    }

    public func toggleVisibility() {
        if self.isVisible {
            self.minimizeWindow()
        } else {
            resizeToFitContent(animated: false)
            let needsInteractiveForm = appState.map { !$0.isAuthenticated || $0.needsSessionAPIKey } ?? false
            if needsInteractiveForm {
                NSApp.activate(ignoringOtherApps: true)
                self.makeKeyAndOrderFront(nil)
            } else {
                // Non-activating HUD stays above active calls/IDEs without stealing keyboard focus.
                self.orderFrontRegardless()
            }
        }
    }
}
