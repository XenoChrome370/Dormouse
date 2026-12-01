import SwiftUI

/// Side-by-side tiling of two WKWebView tab containers.
struct SplitViewContainer: View {
    @ObservedObject var tabs: TabManager

    var body: some View {
        if tabs.isSplitViewEnabled,
           let primaryID = tabs.activeTabID,
           let secondaryID = tabs.splitSecondaryTabID,
           let primary = tabs.webView(for: primaryID),
           let secondary = tabs.webView(for: secondaryID)
        {
            HSplitView {
                WebViewHost(webView: primary)
                    .frame(minWidth: 240)
                WebViewHost(webView: secondary)
                    .frame(minWidth: 240)
            }
        } else if let id = tabs.activeTabID, let webView = tabs.webView(for: id) {
            WebViewHost(webView: webView)
        } else {
            Color.black.opacity(0.02)
        }
    }
}
