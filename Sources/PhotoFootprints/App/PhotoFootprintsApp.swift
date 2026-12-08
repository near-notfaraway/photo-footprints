import SwiftUI
import PhotoFootprintsCore

@main
struct PhotoFootprintsApp: App {
    @State private var library = LibraryModel(library: PhotoKitLibrary())

    var body: some Scene {
        Window("照片足迹", id: "library") {
            LibraryView(model: library)
                .frame(minWidth: 990, minHeight: 730)
        }
        .defaultSize(width: 1100, height: 740)
    }
}
