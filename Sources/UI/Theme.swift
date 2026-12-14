import SwiftUI
import AppKit

public extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

public struct Theme {
    // MARK: - Neutral Dark Studio Surfaces
    public static let surfaceLowest = Color(hex: 0x090A0D)
    public static let surface = Color(hex: 0x0E1014)
    public static let surfaceLow = Color(hex: 0x13161B)
    public static let surfaceContainer = Color(hex: 0x181C22)
    public static let surfaceHigh = Color(hex: 0x20252D)
    public static let surfaceHighest = Color(hex: 0x2A303A)

    // MARK: - Studio Foregrounds & Hairline Borders
    public static let onSurface = Color(hex: 0xF2F4F8)
    public static let onSurfaceVariant = Color(hex: 0xB8C0CC)
    public static let mutedText = Color(hex: 0x7D8594)
    public static let outlineVariant = Color(hex: 0x343B47)
    public static let borderSubtle = Color.white.opacity(0.08)
    public static let borderMedium = Color.white.opacity(0.14)

    // MARK: - Brand & Semantic Accents (Zero Violet)
    public static let primaryBlue = Color(hex: 0x2B7FFF)
    public static let primaryLight = Color(hex: 0x8AB8FF)
    public static let primaryContainer = Color(hex: 0x102A52)
    // Cool steel blue remap so all callers stay neutral-blue with zero violet hue.
    public static let secondaryViolet = Color(hex: 0x7AA2F7)
    public static let secondaryContainer = Color(hex: 0x162847)
    public static let tertiaryGreen = Color(hex: 0x34D399)
    public static let tertiaryContainer = Color(hex: 0x065F46)
    public static let warningAmber = Color(hex: 0xF5A623)
    public static let errorCoral = Color(hex: 0xF87171)
    public static let errorRed = Color(hex: 0xEF4444)

    // Legacy / Semantic Aliases preserved for full compatibility
    public static let accentColor = primaryBlue
    public static let listeningColor = tertiaryGreen
    public static let pausedColor = warningAmber
    public static let stoppedColor = mutedText
    public static let questionColor = secondaryViolet
    public static let answerColor = primaryLight
    public static let liveBadgeColor = tertiaryGreen

    // MARK: - Geometry
    public static let fullHUDWidth: CGFloat = 440
    public static let pillHUDWidth: CGFloat = 340
    public static let cardCornerRadius: CGFloat = 16
    public static let innerCornerRadius: CGFloat = 12
    public static let buttonCornerRadius: CGFloat = 8

    // MARK: - Materials & Glass
    public static let hudBackground = Color(hex: 0x0E1014, alpha: 0.90)
    public static let cardBackground = Color(hex: 0x13161B, alpha: 0.94)
    public static let elevatedBackground = Color(hex: 0x181C22, alpha: 0.96)
    public static let sectionBackground = Color(hex: 0x090A0D, alpha: 0.88)
    public static let borderStroke = Color.white.opacity(0.12)
    public static let innerHighlight = Color.white.opacity(0.06)
}

// MARK: - Reusable Stitch Surface Modifier

public struct StitchCardModifier: ViewModifier {
    let background: Color
    let cornerRadius: CGFloat
    let borderColor: Color
    let lineWidth: CGFloat

    public func body(content: Content) -> some View {
        content
            .background(background, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(borderColor, lineWidth: lineWidth)
            )
    }
}

public extension View {
    func stitchCard(
        background: Color = Theme.surfaceLow,
        cornerRadius: CGFloat = Theme.innerCornerRadius,
        borderColor: Color = Theme.borderSubtle,
        lineWidth: CGFloat = 1
    ) -> some View {
        modifier(StitchCardModifier(
            background: background,
            cornerRadius: cornerRadius,
            borderColor: borderColor,
            lineWidth: lineWidth
        ))
    }
}

// MARK: - Shared Stitch Components

public struct StitchStatusPill: View {
    public let text: String
    public let color: Color
    public var systemImage: String?
    public var showDot: Bool

    public init(_ text: String, color: Color, systemImage: String? = nil, showDot: Bool = false) {
        self.text = text
        self.color = color
        self.systemImage = systemImage
        self.showDot = showDot
    }

    public var body: some View {
        HStack(spacing: 5) {
            if showDot {
                Circle()
                    .fill(color)
                    .frame(width: 5.5, height: 5.5)
            } else if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 9.5, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .foregroundColor(color)
        .padding(.horizontal, 7.5)
        .padding(.vertical, 3)
        .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(color.opacity(0.24), lineWidth: 0.75)
        )
    }
}

public struct StitchKeycapBadge: View {
    public let keys: String

    public init(_ keys: String) {
        self.keys = keys
    }

    public var body: some View {
        Text(keys)
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .foregroundColor(Theme.onSurfaceVariant)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 5.5)
            .padding(.vertical, 2)
            .background(Theme.surfaceHigh, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .stroke(Theme.borderMedium, lineWidth: 1)
            )
    }
}

public struct StitchEqualizerBars: View {
    public let level: Float
    public let isActive: Bool
    public let isPaused: Bool
    public let barCount: Int
    public let maxHeight: CGFloat

    public init(level: Float, isActive: Bool, isPaused: Bool = false, barCount: Int = 6, maxHeight: CGFloat = 14) {
        self.level = level
        self.isActive = isActive
        self.isPaused = isPaused
        self.barCount = barCount
        self.maxHeight = maxHeight
    }

    private let weights: [CGFloat] = [0.45, 0.85, 1.0, 0.72, 0.92, 0.52, 0.68, 0.4]

    public var body: some View {
        HStack(spacing: 2.5) {
            ForEach(0..<barCount, id: \.self) { index in
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(barColor(for: index))
                    .frame(width: 2.5, height: barHeight(for: index))
                    .animation(.spring(response: 0.18, dampingFraction: 0.55), value: level)
            }
        }
        .frame(height: maxHeight)
    }

    private func barColor(for index: Int) -> Color {
        guard isActive else { return Theme.mutedText.opacity(0.45) }
        if isPaused { return Theme.warningAmber }
        return index < barCount / 2 ? Theme.tertiaryGreen : Theme.primaryBlue
    }

    private func barHeight(for index: Int) -> CGFloat {
        guard isActive && !isPaused else { return 3.5 }
        let weight = weights[index % weights.count]
        let normalized = max(0.18, min(1.0, CGFloat(level) * 1.4 + 0.15))
        return max(3.5, min(maxHeight, maxHeight * weight * normalized))
    }
}

public struct StitchAudioRMSMeter: View {
    public let level: Float
    public let isListening: Bool
    public let isPaused: Bool
    private let segments = 7

    public init(level: Float, isListening: Bool, isPaused: Bool) {
        self.level = level
        self.isListening = isListening
        self.isPaused = isPaused
    }

    private var activeSegmentCount: Int {
        guard isListening && !isPaused else { return 0 }
        let clamped = max(0.0, min(1.0, Double(level)))
        return max(1, Int((clamped * Double(segments)).rounded(.up)))
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Audio Input RMS")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(Theme.mutedText)
                    .lineLimit(1)
                Spacer()
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 6, height: 6)
            }

            HStack(spacing: 3) {
                ForEach(0..<segments, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(segmentColor(for: index))
                        .frame(height: 4)
                        .animation(.easeOut(duration: 0.14), value: activeSegmentCount)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .stitchCard(background: Theme.surfaceLowest, cornerRadius: 8, borderColor: Theme.borderSubtle)
    }

    private var statusDotColor: Color {
        if !isListening { return Theme.mutedText.opacity(0.6) }
        return isPaused ? Theme.warningAmber : Theme.tertiaryGreen
    }

    private func segmentColor(for index: Int) -> Color {
        guard index < activeSegmentCount else {
            return Theme.surfaceHigh
        }
        if index < 4 { return Theme.tertiaryGreen }
        if index < 6 { return Theme.primaryBlue }
        return Theme.warningAmber
    }
}

public struct VisualEffectBlur: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    var state: NSVisualEffectView.State = .active

    public init(material: NSVisualEffectView.Material = .hudWindow,
                blendingMode: NSVisualEffectView.BlendingMode = .behindWindow,
                state: NSVisualEffectView.State = .active) {
        self.material = material
        self.blendingMode = blendingMode
        self.state = state
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}

@MainActor
public struct HUDCircleIconButton: View {
    public let systemName: String
    public var iconSize: CGFloat = 10
    public var weight: Font.Weight = .semibold
    public var isSelected: Bool = false
    public var selectedColor: Color = Theme.primaryBlue
    public var tintOverride: Color? = nil
    public var helpText: String
    public var action: () -> Void

    @State private var isHovered: Bool = false

    public init(
        systemName: String,
        iconSize: CGFloat = 10,
        weight: Font.Weight = .semibold,
        isSelected: Bool = false,
        selectedColor: Color = Theme.primaryBlue,
        tintOverride: Color? = nil,
        help: String,
        action: @escaping () -> Void
    ) {
        self.systemName = systemName
        self.iconSize = iconSize
        self.weight = weight
        self.isSelected = isSelected
        self.selectedColor = selectedColor
        self.tintOverride = tintOverride
        self.helpText = help
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: iconSize, weight: weight))
                .foregroundColor(foregroundTint)
                .frame(width: 22, height: 22)
                .background(backgroundFill)
                .clipShape(Circle())
                .overlay(
                    Circle().stroke(borderStroke, lineWidth: 1)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .contentShape(Circle())
        .onHover { isHovered = $0 }
        .accessibilityLabel(helpText)
        .help(helpText)
    }

    private var foregroundTint: Color {
        if let tintOverride { return tintOverride }
        if isSelected { return selectedColor }
        return isHovered ? Theme.onSurface : Theme.onSurfaceVariant
    }

    private var backgroundFill: Color {
        if isSelected { return selectedColor.opacity(isHovered ? 0.26 : 0.18) }
        return isHovered ? Theme.surfaceHighest : Theme.surfaceHigh
    }

    private var borderStroke: Color {
        if isSelected { return selectedColor.opacity(isHovered ? 0.55 : 0.4) }
        return isHovered ? Theme.borderMedium : Theme.borderSubtle
    }
}

@MainActor
public struct HUDMinimizeButton: View {
    @State private var isHovered: Bool = false
    public var action: () -> Void

    public init(action: (() -> Void)? = nil) {
        self.action = action ?? { (FloatingHUDWindow.shared ?? FloatingHUDWindow.current)?.minimizeWindow() }
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: "minus")
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(isHovered ? Theme.onSurface : Theme.mutedText)
                .frame(width: 22, height: 22)
                .background(isHovered ? Theme.surfaceHighest : Theme.surfaceHigh)
                .clipShape(Circle())
                .overlay(Circle().stroke(Theme.borderSubtle, lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .contentShape(Circle())
        .onHover { isHovered = $0 }
        .accessibilityLabel("Hide Floating HUD")
        .help("Hide Floating HUD (Cmd+M)")
    }
}
