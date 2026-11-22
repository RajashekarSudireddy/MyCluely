import AppKit
import Combine
import SwiftUI

@MainActor
public final class FloatingHUDWindow: NSPanel {
    public static weak var shared: FloatingHUDWindow?
    private var hostingController: NSHostingController<FloatingHUDView>?
    private var measurementController: NSHostingController<FloatingHUDView>?
    private var stateObservation: AnyCancellable?
    private var sessionObservation: AnyCancellable?
    private var sizeObservation: NSKeyValueObservation?
    private var appState: AppState?
    private var onGenerateAnswer: ((QAItem) -> Void)?
    private var bodyViewportHeight: CGFloat?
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
        self.isFloatingPanel = true
        self.level = .floating
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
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
        stateObservation = appState.objectWillChange.sink { [weak self] _ in
            self?.scheduleMeasurement()
        }
        sessionObservation = ListeningSessionController.shared.objectWillChange.sink { [weak self] _ in
            self?.scheduleMeasurement()
        }
        sizeObservation = controller.observe(\.preferredContentSize, options: [.old, .new]) { [weak self] _, change in
            guard change.newValue != change.oldValue else { return }
            Task { @MainActor in self?.scheduleMeasurement() }
        }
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
    
    public func positionOnScreen() {
        guard let screen = NSScreen.main else { return }
        let screenRect = screen.visibleFrame
        
        let width = self.frame.width
        let height = self.frame.height
        let padding: CGFloat = 24
        
        // Position at top-right corner by default
        let x = screenRect.maxX - width - padding
        let y = screenRect.maxY - height - padding
        
        self.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
    }
    
    public func updateHeight(_ height: CGFloat, animated: Bool = true) {
        updateGeometry(width: self.frame.width, height: height, animated: animated)
    }

    public func updateGeometry(width: CGFloat, height: CGFloat, animated: Bool = true) {
        let currentFrame = self.frame
        let targetHeight = max(52, min(height, 680))
        let targetWidth = width == Theme.pillHUDWidth ? Theme.pillHUDWidth : Theme.fullHUDWidth
        guard abs(currentFrame.height - targetHeight) > 1 || currentFrame.width != targetWidth else { return }
        
        let newX = currentFrame.maxX - targetWidth
        let newY = currentFrame.maxY - targetHeight
        let newFrame = NSRect(x: newX, y: newY, width: targetWidth, height: targetHeight)
        self.setFrame(newFrame, display: true, animate: animated)
    }
    
    public func minimizeWindow() {
        self.orderOut(nil)
    }

    public func toggleVisibility() {
        if self.isVisible {
            self.minimizeWindow()
        } else {
            resizeToFitContent(animated: false)
            NSApp.activate(ignoringOtherApps: true)
            self.makeKeyAndOrderFront(nil)
        }
    }
}
