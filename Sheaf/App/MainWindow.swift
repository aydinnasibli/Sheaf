import AppKit
import Observation
import PDFKit
import SwiftUI

/// The app's main window: the library, or the PDF that's open on screen.
/// PDFs can also have their own windows (see `PDFWindow`).
struct MainWindow: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            // Tabs while PDFs are open, except in focus mode: only the page then.
            if !workspace.documents.isEmpty && !workspace.isFocusMode {
                OpenTabs()
            }
            Group {
                if let document = workspace.selectedDocument {
                    // One reader for every tab, so its header stays put when
                    // switching; the reader starts its page fresh for each PDF.
                    ReaderScreen(document: document)
                } else {
                    LibraryScreen()
                }
            }
        }
        // Closing the main window keeps its PDFs open, for when it comes back.
        .readerWindow(workspace.mainWindow)
        .onAppear { WindowRouter.shared.attach(openWindow) }
    }
}
