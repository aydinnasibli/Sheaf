import SwiftUI

/// The tabs along the top of the main window while PDFs are open in it:
/// the library first, then each open PDF. Click a tab to show it; × (or
/// File › Close) closes a PDF, and the tab beside it comes on screen.
/// Each tab is as wide as its name, up to a limit; with many open, they
/// narrow and long names end in "…".
struct OpenTabs: View {
    @Environment(Workspace.self) private var workspace

    static let height: CGFloat = 38

    var body: some View {
        HStack(spacing: 4) {
            LibraryTab(isSelected: workspace.isShowingLibrary) {
                workspace.showLibrary()
            }
            ForEach(workspace.documents) { document in
                PDFTab(
                    title: document.title,
                    isSelected: workspace.selectedID == document.id,
                    canCloseOthers: workspace.documents.count > 1
                ) {
                    workspace.select(document.id)
                } close: {
                    workspace.close(document.id)
                } closeOthers: {
                    workspace.closeOthers(than: document.id)
                } openInNewWindow: {
                    workspace.openInNewWindow(document.entry)
                }
                .modifier(WidthCap(maxWidth: 220))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(height: Self.height)
        .frame(maxWidth: .infinity)
        // Part of the header above it; the library and the reader draw the
        // line under it.
        .background(Theme.background)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Open PDFs")
    }
}

/// Keeps a view as wide as its content, but no wider than `maxWidth`; with
/// less room it narrows. (`.frame(maxWidth:)` would stretch it to fill.)
private struct WidthCap: ViewModifier {
    let maxWidth: CGFloat

    func body(content: Content) -> some View {
        CappedLayout(maxWidth: maxWidth) { content }
    }

    private struct CappedLayout: Layout {
        let maxWidth: CGFloat

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            guard let child = subviews.first else { return .zero }
            let width = min(proposal.width ?? .infinity, maxWidth)
            return child.sizeThatFits(ProposedViewSize(width: width, height: proposal.height))
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }
}

/// How a tab looks: the one on screen is filled, the others only tint
/// under the pointer (from the button style).
private struct TabLabel<Content: View>: View {
    let isSelected: Bool
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 7) { content }
            .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
            .foregroundStyle(isSelected ? Theme.ink : Theme.inkMuted)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(isSelected ? Theme.field : .clear, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(isSelected ? Theme.control : .clear, lineWidth: 1))
    }
}

private struct LibraryTab: View {
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            TabLabel(isSelected: isSelected) {
                Image(systemName: "books.vertical")
                Text("Library").lineLimit(1)
            }
        }
        .buttonStyle(.sheaf(cornerRadius: 8))
        .fixedSize()
        .help("Library (\u{21E7}\u{2318}L)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A PDF's tab. Its × takes the place of the document icon, as in Safari:
/// on the tab on screen, and on the others under the pointer or with the
/// keyboard on them. Control-click closes it too.
private struct PDFTab: View {
    let title: String
    let isSelected: Bool
    let canCloseOthers: Bool
    let open: () -> Void
    let close: () -> Void
    let closeOthers: () -> Void
    let openInNewWindow: () -> Void

    @State private var isHovered = false
    @FocusState private var isCloseFocused: Bool

    private var showsClose: Bool { isSelected || isHovered || isCloseFocused }

    var body: some View {
        Button(action: open) {
            TabLabel(isSelected: isSelected) {
                Image(systemName: "doc.richtext")
                    .frame(width: 16)
                    .opacity(showsClose ? 0 : 1)
                    .animation(Theme.hoverAnimation, value: showsClose)
                Text(title).lineLimit(1)
            }
        }
        .buttonStyle(.sheaf(cornerRadius: 8))
        .overlay(alignment: .leading) {
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(Theme.inkMuted)
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.sheaf(cornerRadius: 5))
            .focused($isCloseFocused)
            // Over the document icon.
            .padding(.leading, 9)
            // Faded right out rather than gone, so the keyboard and VoiceOver still reach it.
            .opacity(showsClose ? 1 : 0.001)
            .animation(Theme.hoverAnimation, value: showsClose)
            .help("Close \u{201C}\(title)\u{201D}")
            .accessibilityLabel("Close \(title)")
        }
        .onHover { isHovered = $0 }
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction(named: "Close \u{201C}\(title)\u{201D}", close)
        // Named as File › Close names it.
        .contextMenu {
            Button("Close \u{201C}\(title)\u{201D}", action: close)
            Button("Close Other PDFs", action: closeOthers)
                .disabled(!canCloseOthers)
            Divider()
            Button("Open in New Window", action: openInNewWindow)
        }
    }
}
