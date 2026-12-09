import SwiftUI
import PhotoFootprintsCore

@main
struct PhotoFootprintsApp: App {
    @State private var library = LibraryModel(library: PhotoKitLibrary())

    var body: some Scene {
        Window("照片足迹", id: "library") {
            LibraryView(model: library)
                .frame(minWidth: 760, minHeight: 540)
        }
        .defaultSize(width: 1240, height: 760)
    }
}
