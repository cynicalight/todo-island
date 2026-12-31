// Adapted from CodeIsland (https://github.com/wxtsky/CodeIsland), MIT License,
// Copyright (c) 2026 wxtsky. See THIRD_PARTY_NOTICES.md.
import Metal
import SwiftUI

/// SwiftUI schedules the shaders with its own compositor. No display link, drawable queue
/// or idle render loop. Unbundled SwiftPM runs and machines without Metal use native shapes.
enum IslandGraphics {
    static let library: ShaderLibrary? = {
        guard let url = Bundle.main.url(forResource: "Island", withExtension: "metallib"),
              MTLCreateSystemDefaultDevice() != nil else { return nil }
        return ShaderLibrary(url: url)
    }()
}

struct IslandShell: View, Animatable {
    var topExtension: CGFloat
    var bottomRadius: CGFloat
    let barHeight: CGFloat
    @Environment(\.displayScale) private var scale

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(topExtension, bottomRadius) }
        set { topExtension = newValue.first; bottomRadius = newValue.second }
    }

    var body: some View {
        if let library = IslandGraphics.library {
            Rectangle()
                .fill(library.islandShell(.boundingRect, .float4(IslandLayout.shoulder, topExtension, bottomRadius, scale)))
                .padding(.horizontal, -IslandLayout.shoulder)
                .frame(minHeight: barHeight, alignment: .top)
        } else {
            NotchPanelShape(topExtension: topExtension, bottomRadius: bottomRadius, minHeight: barHeight)
                .fill(.black)
        }
    }
}

struct IslandScrollEdge: View {
    let bottom: Bool

    var body: some View {
        Group {
            if let library = IslandGraphics.library {
                Rectangle().fill(library.islandScrollEdge(.boundingRect, .float(bottom ? 1.0 : 0.0)))
            } else {
                LinearGradient(colors: [.black, .clear], startPoint: bottom ? .bottom : .top,
                               endPoint: bottom ? .top : .bottom)
            }
        }
        .frame(height: bottom ? 18 : 8)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Black island outline: flat top that flares into the menu bar via curved "wings",
/// straight sides, continuous-curvature bottom corners.
struct NotchPanelShape: Shape {
    var topExtension: CGFloat
    var bottomRadius: CGFloat
    /// Fixed minimum height — not animated, so spring overshoot never exposes the notch.
    var minHeight: CGFloat = 0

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

/// Cross-fade in place: no delayed title swap or offscreen blur of the text layer.
struct MorphText: View {
    let text: String
    var font: Font = .system(size: 12, weight: .medium)
    var color: Color = .white

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ text: String, font: Font = .system(size: 12, weight: .medium), color: Color = .white) {
        self.text = text
        self.font = font
        self.color = color
    }

    var body: some View {
        Text(text)
            .font(font)
            .foregroundStyle(color)
            .lineLimit(1)
            .truncationMode(.tail)
            .contentTransition(.opacity)
            .animation(reduceMotion ? nil : IslandAnimation.micro, value: text)
    }
}
