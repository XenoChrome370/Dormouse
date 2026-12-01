import SwiftUI

struct LocationBar: View {
    @ObservedObject var tabs: TabManager
    @FocusState private var focused: Bool
    @State private var draft: String = ""

    var body: some View {
        HStack(spacing: 8) {
            Button(action: { tabs.goBack() }) {
                Image(systemName: "chevron.left")
            }
            .disabled(!(tabs.activeTab?.canGoBack ?? false))
            .buttonStyle(.plain)
            .help("Back (⌘[)")

            Button(action: { tabs.goForward() }) {
                Image(systemName: "chevron.right")
            }
            .disabled(!(tabs.activeTab?.canGoForward ?? false))
            .buttonStyle(.plain)
            .help("Forward (⌘])")

            Button(action: { tabs.reload() }) {
                Image(systemName: tabs.activeTab?.isLoading == true ? "xmark" : "arrow.clockwise")
            }
            .buttonStyle(.plain)

            TextField("Search or enter address  ·  !g  !ddg  !yt  !w", text: $draft)
                .textFieldStyle(.plain)
                .focused($focused)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                )
                .onSubmit {
                    tabs.navigateActive(to: draft)
                }
                .onChange(of: tabs.activeTabID) { _, _ in
                    syncFromActiveTab()
                }
                .onChange(of: tabs.activeTab?.url) { _, _ in
                    if !focused { syncFromActiveTab() }
                }
        }
        .onAppear { syncFromActiveTab() }
        .onReceive(NotificationCenter.default.publisher(for: .dormouseFocusLocationBar)) { _ in
            focused = true
            draft = tabs.activeTab?.url?.absoluteString ?? draft
        }
    }

    private func syncFromActiveTab() {
        draft = tabs.activeTab?.url?.absoluteString ?? ""
    }
}

extension Notification.Name {
    static let dormouseFocusLocationBar = Notification.Name("dormouse.focusLocationBar")
}
