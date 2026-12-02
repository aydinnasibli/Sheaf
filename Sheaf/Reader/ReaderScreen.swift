import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// An open PDF on screen: asks for a password if it has one, then shows the
/// reader. The loading itself happens in `OpenDocument`.
struct ReaderScreen: View {
    let document: OpenDocument

    @Environment(Workspace.self) private var workspace
    @Environment(ReaderWindow.self) private var readerWindow
    @State private var isDropTargeted = false

    var body: some View {
        Group {
            switch document.phase {
            case .loading:
                DelayedProgressView()
            case .downloading:
                // In its own window, cancelling closes the window.
                DownloadingView(download: document.download, cancelTitle: readerWindow.isMain ? "Cancel" : "Close Window") {
                    workspace.close(document.id)
                }
            case .locked:
                UnlockView { document.unlock(with: $0) }
            case .ready(let model):
                ReaderLayout(model: model, document: document)
            case .failed(let title, let message):
                VStack(spacing: 14) {
                    Image(systemName: "doc.questionmark")
                        .font(.system(size: 40))
                        .foregroundStyle(Theme.inkMuted)
                    Text(title).font(Theme.display(20)).foregroundStyle(Theme.ink)
                    Text(message)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.inkMuted)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 380)
                    // In its own window, closing the PDF closes the window.
                    PrimaryButton(title: readerWindow.isMain ? "Back to Library" : "Close Window") {
                        workspace.close(document.id)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // The window keeps its own smallest size (see `ReaderWindow`); in the
        // main window the reader fits under the tabs within it.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .navigationTitle(document.title)
        .toolbar {
            if document.model == nil {
                ToolbarItem(placement: .navigation) {
                    HStack(spacing: 12) {
                        // A PDF's own window has no library to go back to.
                        if readerWindow.isMain {
                            SquareIconButton(label: "Back to library (\u{21E7}\u{2318}L)", systemImage: "chevron.left") {
                                workspace.showLibrary()
                            }
                        }
                        Text(document.title)
                            .font(Theme.display(15))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                    }
                }
                .plainBackground()
            }
        }
        .sheafHeader()
        // PDFs dropped from Finder open here (and join the library); the PDFs
        // in dropped folders join the library.
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter { LibraryStore.isPDF($0) || LibraryStore.isFolder($0) }
            guard !files.isEmpty else { return false }
            WindowRouter.shared.open(urls: files)
            return true
        } isTargeted: { isDropTargeted = $0 }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .padding(10)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// A spinner that appears only if loading takes a moment, so quick loads
/// don't flash it.
private struct DelayedProgressView: View {
    @State private var isShown = false

    var body: some View {
        ProgressView()
            .opacity(isShown ? 1 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task {
                try? await Task.sleep(for: .milliseconds(300))
                withAnimation(Theme.hoverAnimation) { isShown = true }
            }
    }
}

/// Header, thumbnail strip, page and Highlights panel (C · Reader mockup).
struct ReaderLayout: View {
    @Bindable var model: ReaderModel
    let document: OpenDocument

    @Environment(Workspace.self) private var workspace
    /// The window the reader is in: the main window or the PDF's own.
    @Environment(ReaderWindow.self) private var readerWindow
    @Environment(\.undoManager) private var undoManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(ReaderModel.darkPagesKey) private var darkPages = false
    @State private var pageEntry = ""
    @FocusState private var isSearchFocused: Bool

    private var isFocusMode: Bool { readerWindow.isFocusMode }
    /// The reader's width, as last laid out in this window. Kept by the
    /// window, not here, so a PDF coming on screen (another tab, say) lays
    /// its header out at the right width at once, not twice.
    private var width: CGFloat { readerWindow.header.width }
    /// The side panels sit beside the page when there's room; in a narrow
    /// window their buttons show them over the page instead.
    private var panels: ReaderPanels { readerWindow.panels }

    // What the header shows at each width, so nothing is pushed into the
    // toolbar's overflow menu, down to half a laptop screen (680). Below
    // each width the control goes, or gets shorter, in this order; the
    // menus and shortcuts still do what it does. Even with the widest of
    // each (a picked pen's name, "Two-page scroll", "541–542 (301–302 of
    // 600)"), the title keeps `minimumTitleWidth` at every width.

    /// "xii (14 of 244)" in the page pill; below, only "xii".
    private var showsFullPageNumber: Bool { width >= 1600 }
    private var showsPenNames: Bool { width >= 1540 }
    /// The picked layout's name; below, the layout buttons are icons only,
    /// which leaves room for the zoom controls in a 1280-point window.
    private var showsLayoutName: Bool { width >= 1440 }
    private var showsZoom: Bool { width >= 1240 }
    private var showsLayoutSwitch: Bool { width >= 1100 }
    private var showsPickedPenName: Bool { width >= 860 }
    private var showsFocusButton: Bool { width >= 860 || isFocusMode }
    private var showsSearchButton: Bool { width >= 760 }
    /// The highlighters and the controls on the right at their full size
    /// (they never shrink), as last laid out in this window.
    private var penPickerWidth: CGFloat { readerWindow.header.penPickerWidth }
    private var controlsWidth: CGFloat { readerWindow.header.controlsWidth }
    /// About ten characters of the title.
    private static let minimumTitleWidth: CGFloat = 90
    /// The title gets the header's spare room: the window less the traffic
    /// lights, the two buttons beside the title (one in a PDF's own window),
    /// the other controls and the gaps between them. In a narrow window it's
    /// cut short (the menu's tooltip and Rename… show all of it).
    private var titleWidth: CGFloat {
        let leading: CGFloat = readerWindow.isMain ? 236 : 196
        return min(280, max(Self.minimumTitleWidth, width - leading - penPickerWidth - controlsWidth))
    }

    var body: some View {
        content
            // Each PDF starts fresh: its page, panels, searches and the work
            // it starts on screen…
            .id(document.id)
            // …but the header stays. Switching tabs changes what's in it,
            // without building it again, so it doesn't jump.
            .navigationTitle(model.title)
            .toolbar { header }
    }

    private var content: some View {
        HStack(spacing: 0) {
            if panels.isBeside(.pages) && !isFocusMode {
                PageStrip(model: model)
                Hairline(axis: .vertical)
            }
            pageArea
                .panelOverlay(isPresented: panels.isOver(.pages) && !isFocusMode, edge: .leading) {
                    panels.closeOverlay()
                } panel: {
                    PageStrip(model: model)
                }
                .panelOverlay(isPresented: panels.isOver(.highlights) && !isFocusMode, edge: .trailing) {
                    panels.closeOverlay()
                } panel: {
                    rightPanel
                }
            if panels.isBeside(.highlights) && !isFocusMode {
                Hairline(axis: .vertical)
                rightPanel
            }
        }
        .overlay(alignment: .top) { Hairline() }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: {
            readerWindow.header.width = $0
            panels.setWidth($0)
        }
        .onChange(of: isFocusMode) { panels.closeOverlay() }
        .task(id: model.searchQuery) {
            // Wait for a pause in typing before searching.
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            model.search()
        }
        .onChange(of: model.searchFocusRequest) {
            model.isSearchBarVisible = true
            isSearchFocused = true
        }
        .alert("Go to Page", isPresented: $model.isGoToPagePresented) {
            TextField("Page", text: $pageEntry)
            Button("Go") {
                // A printed page number ("xii", "245") or one counted from the start.
                if !model.goToPage(typed: pageEntry) { NSSound.beep() }
                pageEntry = ""
            }
            Button("Cancel", role: .cancel) { pageEntry = "" }
        } message: {
            Text(model.goToPagePrompt)
        }
        .onChange(of: darkPages) { model.applyPageColors() }
        .task {
            model.undoManager = undoManager
            // Dark Pages may have been switched while another PDF was on screen.
            model.applyPageColors()
            model.restoreReadingPosition()
            model.startBackgroundWork()
            // Esc acts on the window the PDF is in now, which changes when
            // it moves to its own window or back.
            model.pdfView.onEscape = { [readerWindow, weak model] in
                // Esc first puts away a panel shown over the page, then
                // leaves focus mode, then puts down the picked highlighter.
                if readerWindow.panels.closeOverlay() { return true }
                if readerWindow.isFocusMode {
                    readerWindow.isFocusMode = false
                    return true
                }
                guard let model, model.activePen != nil else { return false }
                model.activePen = nil
                return true
            }
        }
        .task(id: document.isSearchPending) {
            // Find (⌘F) while the PDF was still opening: search now.
            guard document.isSearchPending else { return }
            document.isSearchPending = false
            await Task.yield()
            model.searchFocusRequest += 1
        }
        .task(id: document.pendingHighlightID) {
            // Opened from a highlight in the library: scroll to it.
            guard let id = document.pendingHighlightID else { return }
            await Task.yield()
            if let record = model.highlight(id: id) { model.go(to: record) }
            document.pendingHighlightID = nil
        }
        .task(id: document.pendingPageIndex) {
            // Opened from a search match in the library: go to its page.
            guard let index = document.pendingPageIndex else { return }
            await Task.yield()
            model.goToPage(number: index + 1)
            document.pendingPageIndex = nil
        }
        .onDisappear {
            model.suspend()
            panels.closeOverlay()
        }
    }

    /// Highlights, or the search results while searching.
    private var rightPanel: some View {
        Group {
            if model.isShowingSearchResults {
                SearchResultsPanel(model: model)
                    .transition(.opacity)
            } else {
                HighlightsPanel(model: model)
                    .transition(.opacity)
            }
        }
        .frame(width: 312)
        .animation(Theme.motion, value: model.isShowingSearchResults)
    }

    private var pageArea: some View {
        PDFKitView(pdfView: model.pdfView)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.pageCanvas)
            .overlay(alignment: .top) {
                ZStack {
                    if model.isSearchBarVisible {
                        FindBar(model: model, isFocused: $isSearchFocused)
                            .padding(.top, FindBar.topGap)
                            .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    }
                }
                .animation(Theme.motion, value: model.isSearchBarVisible)
            }
            .overlay(alignment: .bottomLeading) {
                ZStack {
                    if let page = model.backPageLabel {
                        Button(action: model.goBack) {
                            Label("Back to page \(page)", systemImage: "arrow.uturn.backward")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(Theme.ink)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .background(Theme.raised, in: Capsule())
                                .overlay(Capsule().strokeBorder(Theme.control, lineWidth: 1))
                        }
                        .buttonStyle(.sheaf(.overlay, in: Capsule()))
                        .shadow(color: Theme.floatingShadow, radius: 10, y: 3)
                        .help("Go back to where you were (\u{2318}[)")
                        .padding(14)
                        .transition(.opacity)
                    }
                }
                .animation(Theme.motion, value: model.backPageNumber)
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: 8) {
                    if let notice = model.pageNotice {
                        PageNotice(text: notice, dismiss: model.dismissPageNotice)
                            .transition(.opacity)
                    }
                    if let error = model.saveError {
                        Text(error)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.ink)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(Theme.raised, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.control))
                            .shadow(color: Theme.floatingShadow, radius: 12, y: 4)
                            .transition(.opacity)
                    }
                }
                .padding(.horizontal, 16)
                // Above the Back button in the corner, when it shows.
                .padding(.bottom, model.backPageNumber == nil ? 14 : 60)
                .animation(Theme.motion, value: model.saveError)
                .animation(Theme.motion, value: model.pageNotice)
            }
    }

    // MARK: Header

    @ToolbarContentBuilder
    private var header: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    if !isFocusMode {
                        SquareIconButton(
                            label: panels.isShowing(.pages) ? "Hide pages and contents (\u{2325}\u{2318}1)" : "Show pages and contents (\u{2325}\u{2318}1)",
                            systemImage: "sidebar.left",
                            isOn: panels.isOver(.pages)
                        ) { panels.toggle(.pages) }
                    }
                    // A PDF's own window has no library to go back to.
                    if readerWindow.isMain {
                        SquareIconButton(label: "Back to library (\u{21E7}\u{2318}L)", systemImage: "chevron.left") {
                            workspace.showLibrary()
                        }
                    }
                }
                ReaderTitleMenu(model: model)
                    .frame(maxWidth: titleWidth, alignment: .leading)
            }
        }
        .plainBackground()

        ToolbarItem(placement: .principal) {
            PenPicker(model: model, compact: !showsPenNames, showsPickedName: showsPickedPenName)
                .fixedSize()
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { readerWindow.header.penPickerWidth = $0 }
        }
        .plainBackground()

        ToolbarItem(placement: .primaryAction) {
            HStack(spacing: 8) {
                if showsLayoutSwitch {
                    LayoutSwitch(model: model, isCompact: !showsLayoutName)
                }
                PagePill(model: model, isCompact: !showsFullPageNumber)
                if showsZoom {
                    ZoomPill(model: model)
                }
                if showsSearchButton {
                    SquareIconButton(label: "Search in this PDF (\u{2318}F)", systemImage: "magnifyingglass", isOn: model.isSearchBarVisible) {
                        if model.isSearchBarVisible {
                            model.closeSearch()
                        } else {
                            model.searchFocusRequest += 1
                        }
                    }
                }
                if showsFocusButton {
                    SquareIconButton(
                        label: isFocusMode ? "Leave focus mode (Esc)" : "Focus mode: only the page, full screen (\u{21E7}\u{2318}F)",
                        systemImage: isFocusMode ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                        isOn: isFocusMode
                    ) { readerWindow.isFocusMode.toggle() }
                }
                if !isFocusMode {
                    SquareIconButton(
                        label: panels.isShowing(.highlights) ? "Hide highlights panel (\u{2325}\u{2318}2)" : "Show highlights panel (\u{2325}\u{2318}2)",
                        systemImage: "sidebar.right",
                        isOn: panels.isOver(.highlights)
                    ) { panels.toggle(.highlights) }
                }
            }
            .fixedSize()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { readerWindow.header.controlsWidth = $0 }
        }
        .plainBackground()
    }
}
