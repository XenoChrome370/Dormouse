import AppKit
import SwiftUI

/// Renders an extension toolbar/settings icon from package assets.
struct ExtensionIconView: View {
    let iconPath: URL?
    var size: CGFloat = 16
    var badgeText: String?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let image = loadedImage {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: "puzzlepiece.extension")
                        .font(.system(size: size * 0.72))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: size, height: size)

            if let badgeText, !badgeText.isEmpty {
                Text(badgeText)
                    .font(.system(size: max(8, size * 0.42), weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 3)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.red))
                    .offset(x: 4, y: 4)
            }
        }
        .frame(width: size + 4, height: size + 4)
    }

    private var loadedImage: NSImage? {
        guard let iconPath else { return nil }
        return NSImage(contentsOf: iconPath)
    }
}
