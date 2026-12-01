import SwiftUI
import WebKit

/// Side-by-side tiling of two WKWebView tab containers with a draggable divider.
struct SplitViewContainer: View {
    @ObservedObject var tabs: TabManager
    @State private var hoveringDivider = false
    @State private var dragStartRatio: CGFloat?

    var body: some View {
        Group {
            if tabs.isSplitViewEnabled,
               let primaryID = tabs.activeTabID,
               let secondaryID = tabs.splitSecondaryTabID,
               primaryID != secondaryID,
               let primary = tabs.webView(for: primaryID),
               let secondary = tabs.webView(for: secondaryID)
            {
                GeometryReader { geo in
                    let ratio = min(0.72, max(0.28, tabs.splitRatio))
                    let dividerWidth: CGFloat = 5
                    let primaryWidth = max(160, (geo.size.width - dividerWidth) * ratio)

                    HStack(spacing: 0) {
                        pane(webView: primary, dimmed: false)
                            .frame(width: primaryWidth)
                            .frame(maxHeight: .infinity)

                        splitDivider(totalWidth: geo.size.width)

                        pane(webView: secondary, dimmed: true)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                tabs.selectTab(secondaryID)
                            }
                    }
                }
            } else if let id = tabs.activeTabID, let webView = tabs.webView(for: id) {
                WebViewHost(webView: webView)
                    .equatable()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Color(nsColor: .windowBackgroundColor)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func pane(webView: WKWebView, dimmed: Bool) -> some View {
        ZStack {
            WebViewHost(webView: webView)
                .equatable()
            if dimmed {
                // Quiet cue that this pane isn't focused — click swaps roles.
                Rectangle()
                    .fill(Color.primary.opacity(0.035))
                    .allowsHitTesting(false)
            }
        }
    }

    private func splitDivider(totalWidth: CGFloat) -> some View {
        let active = hoveringDivider || dragStartRatio != nil
        return ZStack {
            Rectangle()
                .fill(Color.primary.opacity(active ? 0.18 : 0.08))
            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill(Color.accentColor.opacity(active ? 0.9 : 0))
                .frame(width: 2, height: 28)
        }
        .frame(width: 5)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { hoveringDivider = $0 }
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    if dragStartRatio == nil {
                        dragStartRatio = tabs.splitRatio
                    }
                    let base = dragStartRatio ?? tabs.splitRatio
                    let proposed = base + (value.translation.width / max(totalWidth, 1))
                    tabs.splitRatio = min(0.72, max(0.28, proposed))
                }
                .onEnded { _ in
                    dragStartRatio = nil
                }
        )
        .help("Drag to resize")
    }
}
