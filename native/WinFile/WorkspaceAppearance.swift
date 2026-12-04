import AppKit
import SwiftUI

enum WorkspaceAppearance {
    static let ink = Color(nsColor: .systemBlue)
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
