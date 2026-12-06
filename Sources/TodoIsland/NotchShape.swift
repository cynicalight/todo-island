// Adapted from CodeIsland (https://github.com/wxtsky/CodeIsland), MIT License,
// Copyright (c) 2026 wxtsky. See THIRD_PARTY_NOTICES.md.
import SwiftUI

/// Black island outline: flat top that flares into the menu bar via curved "wings",
/// straight sides, continuous-curvature bottom corners.
struct NotchPanelShape: Shape {
    var topExtension: CGFloat
    var bottomRadius: CGFloat
    /// Fixed minimum height — not animated, so spring overshoot never exposes the notch.
    var minHeight: CGFloat = 0

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topExtension, bottomRadius) }
        set {
            topExtension = newValue.first
            bottomRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let ext = topExtension
        let maxY = max(rect.maxY, rect.minY + minHeight)
        let br = min(bottomRadius, rect.width / 4, (maxY - rect.minY) / 2)
        let k: CGFloat = 0.62  // > 0.5523 tightens the curve toward an Apple squircle

        var p = Path()
        p.move(to: CGPoint(x: rect.minX - ext, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX + ext, y: rect.minY))
        p.addCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY + ext),
            control1: CGPoint(x: rect.maxX + ext * 0.35, y: rect.minY),
            control2: CGPoint(x: rect.maxX, y: rect.minY + ext * 0.35)
        )
        p.addLine(to: CGPoint(x: rect.maxX, y: maxY - br))
        p.addCurve(
            to: CGPoint(x: rect.maxX - br, y: maxY),
            control1: CGPoint(x: rect.maxX, y: maxY - br * (1 - k)),
            control2: CGPoint(x: rect.maxX - br * (1 - k), y: maxY)
        )
        p.addLine(to: CGPoint(x: rect.minX + br, y: maxY))
        p.addCurve(
            to: CGPoint(x: rect.minX, y: maxY - br),
            control1: CGPoint(x: rect.minX + br * (1 - k), y: maxY),
            control2: CGPoint(x: rect.minX, y: maxY - br * (1 - k))
        )
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + ext))
        p.addCurve(
            to: CGPoint(x: rect.minX - ext, y: rect.minY),
            control1: CGPoint(x: rect.minX, y: rect.minY + ext * 0.35),
            control2: CGPoint(x: rect.minX - ext * 0.35, y: rect.minY)
        )
        p.closeSubpath()
        return p
    }
}

enum IslandAnimation {
    /// Open: slight bounce.
    static let open = Animation.spring(response: 0.42, dampingFraction: 0.82)
    /// Close: critically damped so the bottom edge never overshoots above the notch.
    static let close = Animation.spring(response: 0.38, dampingFraction: 1.0)
    static let micro = Animation.easeOut(duration: 0.12)
    /// Rows sliding out of the way while one is dragged.
    static let reorder = Animation.spring(response: 0.26, dampingFraction: 0.86)
    /// Window shrinks wait for the running spring to settle.
    static let closeSettle: TimeInterval = 0.5
}

private struct BlurFadeModifier: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        content
            .blur(radius: active ? 5 : 0)
            .opacity(active ? 0 : 1)
    }
}

extension AnyTransition {
    static var blurFade: AnyTransition {
        .modifier(active: BlurFadeModifier(active: true), identity: BlurFadeModifier(active: false))
    }
}

/// Text that briefly blurs when its content changes.
struct MorphText: View {
    let text: String
    var font: Font = .system(size: 12, weight: .medium)
    var color: Color = .white

    @State private var displayed: String
    @State private var blur: CGFloat = 0
    @State private var generation = 0

    init(_ text: String, font: Font = .system(size: 12, weight: .medium), color: Color = .white) {
        self.text = text
        self.font = font
        self.color = color
        _displayed = State(initialValue: text)
    }

    var body: some View {
        Text(displayed)
            .font(font)
            .foregroundStyle(color)
            .lineLimit(1)
            .truncationMode(.tail)
            .blur(radius: blur * 4)
            .opacity(1 - blur * 0.15)
            .onChange(of: text) { _, newText in
                guard newText != displayed else { return }
                generation += 1
                let gen = generation
                withAnimation(.easeOut(duration: 0.1)) { blur = 1 }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(60))
                    guard gen == generation else { return }
                    displayed = newText
                    withAnimation(.easeOut(duration: 0.15)) { blur = 0 }
                }
            }
    }
}
