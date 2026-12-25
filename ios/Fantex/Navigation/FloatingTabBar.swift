import SwiftUI

/// Glassmorphic floating pill tab bar — Home, Explore, Friends, Library — with a
/// separate circular Search button on the trailing side.
///
/// The selected tab expands into a labelled coral capsule that slides between
/// items with `matchedGeometryEffect`; the Friends tab carries an unread badge
/// fed by pending requests + community unread totals.
struct FloatingTabBar: View {
    @Binding var selection: AppTab
    var friendsBadgeCount: Int = 0
    var onSearch: () -> Void

    @Namespace private var selectionNamespace

    var body: some View {
        HStack(spacing: 10) {
            tabPill
            searchButton
        }
        .sensoryFeedback(.selection, trigger: selection)
    }

    // MARK: - Pill

    private var tabPill: some View {
        HStack(spacing: 2) {
            ForEach(AppTab.allCases) { tab in
                tabButton(tab)
            }
        }
        .padding(6)
        .glassPill()
        .shadow(color: .black.opacity(0.42), radius: 22, x: 0, y: 12)
    }

    private func tabButton(_ tab: AppTab) -> some View {
        let isSelected = tab == selection

        return Button {
            guard !isSelected else { return }
            withAnimation(.snappy(duration: 0.32, extraBounce: 0.06)) {
                selection = tab
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: tab.symbolName)
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 24, height: 24)
                    .overlay(alignment: .topTrailing) {
                        if tab == .friends, friendsBadgeCount > 0 {
                            UnreadBadge(count: friendsBadgeCount)
                                .offset(x: 10, y: -7)
                        }
                    }

                if isSelected {
                    Text(tab.title)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .fixedSize()
                        .transition(.opacity.combined(with: .move(edge: .leading)))
                }
            }
            .foregroundStyle(isSelected ? Color.white : Theme.Palette.textSecondary)
            .padding(.horizontal, isSelected ? 14 : 12)
            .frame(height: 44)
            .background {
                if isSelected {
                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Theme.Palette.accent, Theme.Palette.accentDeep],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(.white.opacity(0.28), lineWidth: 0.75)
                        )
                        .shadow(color: Theme.Palette.accent.opacity(0.45), radius: 10, x: 0, y: 4)
                        .matchedGeometryEffect(id: "tab.selection", in: selectionNamespace)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityValue(tab == .friends && friendsBadgeCount > 0 ? "\(friendsBadgeCount) unread" : "")
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : [.isButton])
    }

    // MARK: - Search

    private var searchButton: some View {
        Button(action: onSearch) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.Palette.textPrimary)
                .frame(width: 56, height: 56)
                .background(GlassBackground(cornerRadius: 28, strokeOpacity: 0.28))
                .shadow(color: .black.opacity(0.42), radius: 22, x: 0, y: 12)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Search")
    }
}
