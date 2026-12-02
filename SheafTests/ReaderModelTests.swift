import AppKit
import Foundation
import PDFKit
import Testing
@testable import Sheaf

@MainActor
struct ReaderModelTests {
    private func search(_ model: ReaderModel, for query: String) async throws {
        model.searchQuery = query
        model.search()
        try await waitUntil { !model.isSearching }
    }

    @Test func searchFindsEveryMatchInDocumentOrder() async throws {
        let model = ReaderModel(
            document: TestPDF.make(pages: ["The quick brown fox", "Nothing here", "Another fox and a FOX"]),
            entry: nil, store: nil, fileURL: nil
        )

        try await search(model, for: "fox")

        #expect(model.searchResults.count == 3)
        #expect(model.searchResults.map(\.pageLabel) == ["1", "3", "3"])
        #expect(model.pdfView.highlightedSelections?.count == 3)
    }

    @Test func newQueryReplacesPreviousResults() async throws {
        let model = ReaderModel(document: TestPDF.make(pages: ["brown fox", "fox", "fox"]), entry: nil, store: nil, fileURL: nil)

        // Start one search, then replace it before it can finish.
        model.searchQuery = "fox"
        model.search()
        try await search(model, for: "brown")

        #expect(model.searchResults.count == 1)
        #expect(model.searchResults.allSatisfy { $0.selection?.string?.lowercased() == "brown" })
    }

    @Test func clearingQueryClearsResultsAndHighlights() async throws {
        let model = ReaderModel(document: TestPDF.make(pages: ["fox"]), entry: nil, store: nil, fileURL: nil)
        model.isSearchBarVisible = true
        try await search(model, for: "fox")
        #expect(model.isShowingSearchResults)

        try await search(model, for: "   ")

        #expect(model.searchResults.isEmpty)
        #expect(model.pdfView.highlightedSelections == nil)
        #expect(!model.isShowingSearchResults)
    }

    @Test func nextAndPreviousResultWrapAround() async throws {
        let model = ReaderModel(document: TestPDF.make(pages: ["fox", "fox", "fox"]), entry: nil, store: nil, fileURL: nil)
        try await search(model, for: "fox")
        try #require(model.searchResults.count == 3)

        // The first match shows as soon as it's found.
        #expect(model.selectedResultID == 0)
        model.selectNextResult()
        model.selectNextResult()
        #expect(model.selectedResultID == 2)
        model.selectNextResult()
        #expect(model.selectedResultID == 0)
        model.selectPreviousResult()
        #expect(model.selectedResultID == 2)
    }

    /// A reader in a window, so the page view has a size and pages on screen.
    private func readerInWindow(pages: [String], layout: ReaderModel.PageLayout) throws -> (ReaderModel, NSWindow) {
        // A throwaway preferences domain, so tests never change the app's
        // saved layout, and pages fill the window's width.
        let preferences = try #require(UserDefaults(suiteName: "SheafTests.\(UUID().uuidString)"))
        let model = ReaderModel(document: TestPDF.make(pages: pages), entry: nil, store: nil, fileURL: nil, preferences: preferences)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        // Otherwise closing it frees it a second time.
        window.isReleasedWhenClosed = false
        window.contentView = model.pdfView
        model.layout = layout
        model.pdfView.layoutSubtreeIfNeeded()
        model.restoreReadingPosition()
        return (model, window)
    }

    /// The part of the page view the find bar doesn't cover.
    private func clearOfFindBar(_ view: NSView) -> CGRect {
        var clear = view.bounds
        clear.size.height -= FindBar.coveredHeight
        if view.isFlipped { clear.origin.y += FindBar.coveredHeight }
        return clear
    }

    @Test(arguments: [ReaderModel.PageLayout.scroll, .single])
    func searchShowsTheFirstMatchFromThePageOnScreen(layout: ReaderModel.PageLayout) async throws {
        let (model, window) = try readerInWindow(pages: ["fox", "nothing", "nothing", "fox", "nothing", "fox"], layout: layout)
        defer { window.close() }
        model.goToPage(number: 3)

        try await search(model, for: "fox")

        let selected = try #require(model.selectedResultID.map { model.searchResults[$0] })
        #expect(selected.pageIndex == 3, "Not the match on page 1, which is behind her")
        let page = try #require(model.document.page(at: 3))
        let match = try #require(selected.selection).bounds(for: page)
        #expect(clearOfFindBar(model.pdfView).contains(model.pdfView.convert(match, from: page)))
        // PDFKit knows the page moved, so the page number and progress follow.
        #expect(model.currentPageIndex == 3)
    }

    @Test func withNoMatchFurtherOnSearchShowsTheFirstMatch() async throws {
        let (model, window) = try readerInWindow(pages: ["fox", "nothing", "nothing", "nothing"], layout: .single)
        defer { window.close() }
        model.goToPage(number: 3)

        try await search(model, for: "fox")

        #expect(model.selectedResultID == 0)
        #expect(model.currentPageIndex == 0)
    }

    /// Filling the width, the test PDF's line is far enough down its page
    /// for the page to start at the top of the view; with the whole page
    /// fitting, it's too close to the top and comes to the middle instead.
    @Test(arguments: [false, true])
    func aMatchAtTheTopOfAPageShowsBelowTheFindBar(fitsWholePage: Bool) async throws {
        // The test PDF's line is near the top of the page, where PDFKit's
        // own go(to:) would leave it, under the find bar.
        let (model, window) = try readerInWindow(pages: Array(repeating: "nothing", count: 8) + ["zebra", "nothing"], layout: .scroll)
        defer { window.close() }
        if fitsWholePage { model.zoomToFit() }
        model.isSearchBarVisible = true

        try await search(model, for: "zebra")

        let result = try #require(model.selectedResultID.map { model.searchResults[$0] })
        let page = try #require(model.document.page(at: 8))
        let match = model.pdfView.convert(try #require(result.selection).bounds(for: page), from: page)
        #expect(clearOfFindBar(model.pdfView).contains(match))
        if !fitsWholePage {
            #expect(model.currentPageIndex == 8, "The page shown starts at its top, not at the end of the page before")
        }
    }

    @Test func backReturnsToWhereTheSearchStartedNotToEachMatch() async throws {
        let pages = ["start"] + Array(repeating: "nothing", count: 3) + ["zebra", "nothing", "nothing", "zebra", "nothing"]
        let (model, window) = try readerInWindow(pages: pages, layout: .single)
        defer { window.close() }

        // Typing "zeb", then "zebra": each shows the first match.
        try await search(model, for: "zeb")
        try await search(model, for: "zebra")
        #expect(model.currentPageIndex == 4)
        model.selectNextResult()
        #expect(model.currentPageIndex == 7)

        #expect(model.backPageNumber == 1)
        model.goBack()
        #expect(model.currentPageIndex == 0)
        #expect(!model.canGoBack)
    }

    @Test func doneTakesAwayTheMatchItShowed() async throws {
        let model = ReaderModel(document: TestPDF.make(pages: ["The quick brown fox"]), entry: nil, store: nil, fileURL: nil)
        model.isSearchBarVisible = true
        try await search(model, for: "fox")
        #expect(model.pdfView.currentSelection?.string == "fox")

        model.closeSearch()

        // Not left in the page in the find color, looking like a highlight.
        #expect(model.pdfView.currentSelection == nil)
    }

    @Test func aNewWordTakesAwayTheMatchOfTheOldOne() async throws {
        let model = ReaderModel(document: TestPDF.make(pages: ["The quick brown fox"]), entry: nil, store: nil, fileURL: nil)
        try await search(model, for: "fox")
        #expect(model.pdfView.currentSelection?.string == "fox")

        try await search(model, for: "wolf")

        #expect(model.pdfView.currentSelection == nil)
    }

    @Test func doneKeepsTextSelectedAfterTheSearch() async throws {
        let model = ReaderModel(document: TestPDF.make(pages: ["The quick brown fox"]), entry: nil, store: nil, fileURL: nil)
        try await search(model, for: "fox")
        // She selects other words while the search is still open.
        model.pdfView.currentSelection = try #require(model.document.findString("quick", withOptions: []).first)

        model.closeSearch()

        #expect(model.pdfView.currentSelection?.string == "quick")
    }

    @Test func pickingAHighlighterGivesThePagesItsPointer() {
        let model = ReaderModel(document: TestPDF.make(pages: ["fox"]), entry: nil, store: nil, fileURL: nil)

        model.choosePen(.question)
        #expect(model.pdfView.pen == .question)
        model.choosePen(.question)
        #expect(model.pdfView.pen == nil, "Clicking it again puts it down")

        let cursor = PenCursor.cursor(for: .definition)
        #expect(cursor.hotSpot == NSPoint(x: PenCursor.diameter / 2, y: PenCursor.diameter / 2), "It points from its middle")
        #expect(cursor === PenCursor.cursor(for: .definition), "Made once per color")
    }

    @Test func snippetShowsTheLineWithTheMatchInBold() async throws {
        let model = ReaderModel(document: TestPDF.make(pages: ["The quick brown fox"]), entry: nil, store: nil, fileURL: nil)
        try await search(model, for: "brown")

        let snippet = model.snippet(for: try #require(model.searchResults.first))
        #expect(String(snippet.characters) == "The quick brown fox")
        let bold = snippet.runs
            .filter { $0.inlinePresentationIntent == .stronglyEmphasized }
            .map { String(snippet[$0.range].characters) }
        #expect(bold == ["brown"])
    }

    @Test func searchStopsAtTheResultLimit() async throws {
        // 80 pages of 15 matches each (a line that fits on the page): 1,200 in all.
        let line = Array(repeating: "fox", count: 15).joined(separator: " ")
        let model = ReaderModel(document: TestPDF.make(pages: Array(repeating: line, count: 80)), entry: nil, store: nil, fileURL: nil)

        try await search(model, for: "fox")

        #expect(model.searchResults.count == ReaderModel.searchResultLimit)
        #expect(model.hasMoreResults)
        #expect(model.searchResults.map(\.id) == Array(0..<ReaderModel.searchResultLimit))
        #expect(model.pdfView.highlightedSelections?.count == ReaderModel.searchResultLimit)

        // A new search starts over.
        try await search(model, for: "wolf")
        #expect(!model.hasMoreResults)
        #expect(model.searchResults.isEmpty)
    }

    @Test func goToPageIgnoresNumbersOutsideTheDocument() {
        let model = ReaderModel(document: TestPDF.make(pages: ["one", "two"]), entry: nil, store: nil, fileURL: nil)

        model.goToPage(number: 0)
        model.goToPage(number: 3)
        model.goToPage(number: -5)

        #expect(model.currentPageIndex == 0)
    }

    @Test func outlineMirrorsThePDFTableOfContents() throws {
        let document = TestPDF.make(pages: ["one", "two"])
        let root = PDFOutline()
        let chapter = PDFOutline()
        chapter.label = "Chapter 1"
        chapter.destination = PDFDestination(page: try #require(document.page(at: 0)), at: .zero)
        let section = PDFOutline()
        section.label = "Section 1.1"
        section.destination = PDFDestination(page: try #require(document.page(at: 1)), at: .zero)
        chapter.insertChild(section, at: 0)
        root.insertChild(chapter, at: 0)
        document.outlineRoot = root

        let model = ReaderModel(document: document, entry: nil, store: nil, fileURL: nil)

        #expect(model.outline.map(\.title) == ["Chapter 1"])
        #expect(model.outline.first?.children?.map(\.title) == ["Section 1.1"])
        #expect(model.outline.first?.children?.first?.children == nil)

        // The Contents list: flattened, indented, with start pages.
        #expect(model.outlineRows.map(\.title) == ["Chapter 1", "Section 1.1"])
        #expect(model.outlineRows.map(\.depth) == [0, 1])
        #expect(model.outlineRows.map(\.pageIndex) == [0, 1])
        #expect(model.currentOutlineRowID == 0)
    }

    @Test func backReturnsToWhereAJumpStartedButIgnoresPageTurns() throws {
        let document = TestPDF.make(pages: ["1", "2", "3", "4", "5"])
        let preferences = try #require(UserDefaults(suiteName: "SheafTests.\(UUID().uuidString)"))
        let model = ReaderModel(document: document, entry: nil, store: nil, fileURL: nil, preferences: preferences)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 500), styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView = model.pdfView
        model.layout = .single
        model.restoreReadingPosition()
        #expect(!model.canGoBack)

        model.goToNextPage()
        #expect(!model.canGoBack, "Turning a page isn't a jump")

        model.goToPage(number: 4)
        #expect(model.backPageNumber == 2)

        model.goBack()
        #expect(model.pdfView.currentPage == document.page(at: 1))
        #expect(!model.canGoBack)
        #expect(model.canGoForward)

        model.goForward()
        #expect(model.pdfView.currentPage == document.page(at: 3))
        #expect(model.backPageNumber == 2)

        // A new jump clears Forward.
        model.goBack()
        model.goToPage(number: 5)
        #expect(!model.canGoForward)
    }

    @Test func emptyOutlineWhenPDFHasNone() {
        let model = ReaderModel(document: TestPDF.make(pages: ["one"]), entry: nil, store: nil, fileURL: nil)
        #expect(model.outline.isEmpty)
    }
}
