import AIStatusKit
import SwiftUI

@main
struct AIStatusAppRunner: App {
    private let store = AppStateStore.makeLive()

    var body: some Scene {
        AIStatusScenes.menuBar(store: store)
        AIStatusScenes.settings(store: store)
    }
}
