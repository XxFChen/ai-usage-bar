import AppKit
import SwiftUI
import UsageBarCore

extension AIProviderID {
    var brandColor: Color {
        switch self {
        case .chatgpt: return Color(red: 0.06, green: 0.64, blue: 0.50) // OpenAI Emerald
        case .claude: return Color(red: 0.85, green: 0.47, blue: 0.34)  // Anthropic Terracotta
        case .gemini: return Color(red: 0.26, green: 0.52, blue: 0.96)  // Google Blue
        }
    }

    var symbolName: String {
        switch self {
        case .chatgpt: return "sparkles"
        case .claude: return "sun.max.fill"
        case .gemini: return "diamond.fill"
        }
    }
}

extension QuotaHealth {
    var color: Color {
        switch self {
        case .healthy: return Color(red: 0.16, green: 0.78, blue: 0.52)
        case .warning: return Color(red: 0.96, green: 0.68, blue: 0.18)
        case .critical: return Color(red: 0.94, green: 0.32, blue: 0.32)
        case .unknown: return .secondary
        }
    }
}

struct QuotaProgressBar: View {
    let remainingPercent: Double
    let tint: Color
    var height: CGFloat = 6

    private var clampedFraction: CGFloat {
        CGFloat(max(0, min(1, remainingPercent / 100.0)))
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.12))
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.88), tint],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(clampedFraction > 0 ? height : 0, proxy.size.width * clampedFraction))
                    .animation(.easeOut(duration: 0.35), value: clampedFraction)
            }
        }
        .frame(height: height)
    }
}

struct VisualEffectBackground: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    init(
        material: NSVisualEffectView.Material = .hudWindow,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    ) {
        self.material = material
        self.blendingMode = blendingMode
    }

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}
