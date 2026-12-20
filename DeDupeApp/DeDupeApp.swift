import SwiftUI

@main
struct DeDupeApp: App {
    @State private var model = ScanModel()

    var body: some Scene {
        Window("DeDupe", id: "main") {
            ContentView(model: model)
                .frame(minWidth: 760, minHeight: 460)
        }
    }
}
