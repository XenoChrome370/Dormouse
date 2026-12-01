import SwiftUI

/// Side-by-side tiling of two WKWebView tab containers.
struct SplitViewContainer: View {
    @ObservedObject var tabs: TabManager

    var body: some View {
        Group {
            if tabs.isSplitViewEnabled,
               let primaryID = tabs.activeTabID,
               let secondaryID = tabs.splitSecondaryTabID,
               primaryID != secondaryID,
               let primary = tabs.webView(for: primaryID),
               let secondary = tabs.webView(for: secondaryID)
            {
                HStack(spacing: 1) {
                    WebViewHost(webView: primary)
                        .equatable()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    Divider()
                    WebViewHost(webView: secondary)
                        .equatable()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if let id = tabs.activeTabID, let webView = tabs.webView(for: id) {
                WebViewHost(webView: webView)
                    .equatable()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Color.black.opacity(0.02)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}
