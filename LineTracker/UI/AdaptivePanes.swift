import SwiftUI

/// Two panes when there is room, one column when there is not.
///
/// - iPhone Duo's inner screen: the system's split arrangement. It uses `ratio` when the phone is flat and
///   moves the panes to either side of the fold when it is partly closed, whichever way it is held.
/// - Any other iPhone in landscape: side by side.
/// - Portrait, or a Duo that is closed: `compact`.
struct AdaptivePanes<Primary: View, Secondary: View, Compact: View>: View {
    /// Share of the width for the first pane.
    var ratio: CGFloat = 0.5
    /// Space between the panes.
    var gap: CGFloat = 12
    @ViewBuilder var primary: () -> Primary
    @ViewBuilder var secondary: () -> Secondary
    @ViewBuilder var compact: () -> Compact
    @State private var hasFold = false

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > geo.size.height
            Group {
                if #available(iOS 27.1, *), hasFold {
                    ArrangementView {
                        primary().splitArrangementLayoutRatio(idealHorizontal: ratio, idealVertical: 0.5)
                    } secondary: {
                        secondary().padding(wide ? .leading : .top, gap)
                    }
                    .arrangementViewStyle(.split)
                } else if wide && geo.size.width >= 640 {
                    // Not an ArrangementView: without a fold it may hide the second pane when space is tight.
                    HStack(spacing: 0) {
                        primary().frame(width: geo.size.width * ratio)
                        secondary().frame(maxWidth: .infinity).padding(.leading, gap)
                    }
                } else {
                    compact()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .detectFold($hasFold)
    }
}

extension View {
    /// True while the view is on a folding screen, flat or not. Whether it is folded *right now* is left to
    /// `ArrangementView`: SwiftUI can report that a layout pass late, and reading it during layout causes cycles.
    func detectFold(_ hasFold: Binding<Bool>) -> some View {
        onGeometryChange(for: Bool.self) { geo in
            guard #available(iOS 27.1, *) else { return false }
            return !geo.reservedRegions(kind: .division, options: .includeInactive).isEmpty
        } action: { hasFold.wrappedValue = $0 }
    }
}
