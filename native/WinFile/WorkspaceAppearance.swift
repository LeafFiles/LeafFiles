import AppKit
import SwiftUI

enum WorkspaceAppearance {
    static let ink = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.45, green: 0.84, blue: 0.67, alpha: 1)
            : NSColor(srgbRed: 0.10, green: 0.39, blue: 0.29, alpha: 1)
    })
    static let action = Color(red: 0.11, green: 0.41, blue: 0.31)
}

struct WorkspaceHeading: View {
    let title: String
    let symbol: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 19, weight: .semibold))
                .foregroundStyle(WorkspaceAppearance.ink).frame(width: 38, height: 38)
                .background(WorkspaceAppearance.ink.opacity(0.1), in: RoundedRectangle(cornerRadius: 11))
                .accessibilityHidden(true)
            Text(title).font(.system(size: 23, weight: .semibold)).lineLimit(1)
                .truncationMode(.middle).accessibilityAddTraits(.isHeader)
        }
    }
}

struct WorkspacePrimaryButton: ButtonStyle {
    var onDark = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.callout.weight(.semibold)).foregroundStyle(onDark ? WorkspaceAppearance.action : .white)
            .padding(.horizontal, 16).frame(height: 32)
            .background {
                RoundedRectangle(cornerRadius: 8).fill(onDark ? Color.white : WorkspaceAppearance.action)
                    .brightness(configuration.isPressed ? -0.08 : 0)
            }
            .opacity(enabled ? 1 : 0.48)
    }
}

struct WorkspaceFileGlyph: View {
    let symbol: String
    let color: Color

    var body: some View {
        Image(systemName: symbol).font(.system(size: 13, weight: .medium))
            .foregroundStyle(color).frame(width: 26, height: 26)
            .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
            .accessibilityHidden(true)
    }
}
