import JanusCore
import SwiftUI

/// Sidebar → Library → Recently Deleted: opens History & Recovery on that tab.
struct RecentlyDeletedSidebarRow: View {
    @EnvironmentObject private var store: JanusStore
    var theme: JanusTheme

    var body: some View {
        RecentlyDeletedSidebarRowContent(history: store.history, theme: theme)
    }
}

private struct RecentlyDeletedSidebarRowContent: View {
    @EnvironmentObject private var store: JanusStore
    @ObservedObject var history: LibraryHistoryStore
    var theme: JanusTheme

    var body: some View {
        let count = history.deleted.count
        SidebarRow(isSelected: false, theme: theme, verticalPadding: 8) {
            store.showHistory(tab: .recentlyDeleted)
        } content: {
            JanusGlyphView(glyph: .trash, size: 18)
                .frame(width: 18, height: 18)
            Text("Recently Deleted")
                .janusFont(theme, .m)
                .lineLimit(1)
            Spacer(minLength: 4)
            CountBadge(count: count, isWarning: false, theme: theme)
        }
        .accessibilityLabel("Recently Deleted, \(HistoryFormatting.count(count, "item"))")
    }
}
