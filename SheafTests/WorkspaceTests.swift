import AppKit
import Foundation
import PDFKit
import SwiftData
import Testing
@testable import Sheaf

@MainActor
struct WorkspaceTests {
    private let container: ModelContainer
    private let store: LibraryStore
    private let preferences: UserDefaults

    init() throws {
        container = try LibraryStore.makeContainer(inMemory: true)
        store = LibraryStore(context: container.mainContext)
        preferences = try #require(UserDefaults(suiteName: "SheafWorkspaceTests.\(UUID().uuidString)"))
    }

    private func entry(named name: String) throws -> LibraryEntry {
        let folder = FileManager.default.temporaryDirectory.appending(path: "SheafWorkspace-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "\(name).pdf")
        #expect(TestPDF.make(pages: [name]).write(to: url))
        return try #require(store.add(urls: [url]).first)
    }

    /// PDFs load in the background; lets them finish before this test's
    /// library goes away.
    private func finishLoading(_ workspaces: Workspace...) async {
        for document in workspaces.flatMap(\.documents) {
            await document.waitUntilLoaded()
        }
    }

    private func finishLoading(_ documents: [OpenDocument]) async {
        for document in documents {
            await document.waitUntilLoaded()
        }
    }

    @Test func openingShowsThePDFAndBackShowsTheLibrary() async throws {
        let workspace = Workspace(library: store, preferences: preferences)
        let paper = try entry(named: "Paper")

        workspace.open(paper)
        #expect(workspace.selectedDocument?.id == paper.id)
        // The file is read in the background.
        try await waitUntil { workspace.selectedDocument?.model != nil }

        workspace.showLibrary()
        #expect(workspace.isShowingLibrary)
        #expect(workspace.documents.count == 1)
    }

    @Test func openingTheSamePDFTwiceKeepsOneCopy() async throws {
        let workspace = Workspace(library: store, preferences: preferences)
        let paper = try entry(named: "Paper")
        workspace.open(paper)
        workspace.showLibrary()
        workspace.open(paper)
        #expect(workspace.documents.count == 1)
        await finishLoading(workspace)
    }

    @Test func controlTabCyclesThroughLibraryAndOpenPDFs() async throws {
        let workspace = Workspace(library: store, preferences: preferences)
        let first = try entry(named: "First")
        let second = try entry(named: "Second")
        workspace.open(first)
        workspace.open(second)

        workspace.selectNext()
        #expect(workspace.isShowingLibrary)
        workspace.selectNext()
        #expect(workspace.selectedID == first.id)
        workspace.selectPrevious()
        #expect(workspace.isShowingLibrary)
        await finishLoading(workspace)
    }

    @Test func closingThePDFOnScreenReturnsToTheLibrary() async throws {
        let workspace = Workspace(library: store, preferences: preferences)
        let paper = try entry(named: "Paper")
        workspace.open(paper)
        let document = try #require(workspace.selectedDocument)
        workspace.close(paper.id)
        #expect(workspace.documents.isEmpty)
        #expect(workspace.isShowingLibrary)
        await document.waitUntilLoaded()
    }

    @Test func focusModeLastsWhileSwitchingPDFsAndEndsInTheLibrary() async throws {
        let workspace = Workspace(library: store, preferences: preferences)
        let first = try entry(named: "First")
        let second = try entry(named: "Second")
        workspace.open(first)
        workspace.open(second)
        workspace.isFocusMode = true

        workspace.select(first.id)
        #expect(workspace.isFocusMode)

        workspace.showLibrary()
        #expect(!workspace.isFocusMode)

        workspace.open(first)
        workspace.isFocusMode = true
        let opened = workspace.documents
        // Closing it shows the other PDF, still in focus mode; closing the
        // last one returns to the library, which ends it.
        workspace.close(first.id)
        #expect(workspace.selectedID == second.id)
        #expect(workspace.isFocusMode)
        workspace.close(second.id)
        #expect(!workspace.isFocusMode)
        await finishLoading(opened)
    }

    @Test func closingThePDFOnScreenShowsTheTabBesideIt() async throws {
        let workspace = Workspace(library: store, preferences: preferences)
        let first = try entry(named: "First")
        let second = try entry(named: "Second")
        let third = try entry(named: "Third")
        workspace.open(first)
        workspace.open(second)
        workspace.open(third)
        let opened = workspace.documents
        workspace.select(second.id)

        // The next tab, as in Safari…
        workspace.close(second.id)
        #expect(workspace.selectedID == third.id)
        // …or the one before it, if it was the last…
        workspace.close(third.id)
        #expect(workspace.selectedID == first.id)
        // …or the library, once no PDF is left.
        workspace.close(first.id)
        #expect(workspace.isShowingLibrary)
        await finishLoading(opened)
    }

    @Test func closingAPDFThatIsNotOnScreenKeepsTheOneThatIs() async throws {
        let workspace = Workspace(library: store, preferences: preferences)
        let first = try entry(named: "First")
        let second = try entry(named: "Second")
        workspace.open(first)
        workspace.open(second)
        let opened = workspace.documents

        workspace.close(first.id)

        #expect(workspace.selectedID == second.id)
        await finishLoading(opened)
    }

    @Test func closeOtherPDFsKeepsOnlyThatOne() async throws {
        let workspace = Workspace(library: store, preferences: preferences)
        let first = try entry(named: "First")
        let second = try entry(named: "Second")
        let third = try entry(named: "Third")
        workspace.open(first)
        workspace.open(second)
        workspace.open(third)
        let opened = workspace.documents

        workspace.closeOthers(than: second.id)

        #expect(workspace.documents.map(\.id) == [second.id])
        #expect(workspace.selectedID == second.id)
        await finishLoading(opened)
    }

    @Test func openPDFsAreReopenedNextLaunch() async throws {
        let first = try entry(named: "First")
        let second = try entry(named: "Second")
        let workspace = Workspace(library: store, preferences: preferences)
        workspace.open(first)
        workspace.open(second)

        let relaunched = Workspace(library: store, preferences: preferences, preloadsTabs: true)
        relaunched.restore()

        #expect(relaunched.documents.map(\.id) == [first.id, second.id])
        #expect(relaunched.selectedID == second.id)
        // The PDF on screen loads first, so Sheaf opens quickly…
        #expect(relaunched.documents.map(\.hasStartedLoading) == [false, true])
        // …then the other tab loads in the background, ready when it's clicked.
        try await waitUntil { relaunched.documents[0].hasStartedLoading }
        await relaunched.finishPreloading()
        await finishLoading(workspace, relaunched)
    }
}
