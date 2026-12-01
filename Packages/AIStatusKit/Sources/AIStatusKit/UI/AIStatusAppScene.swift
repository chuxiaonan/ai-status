import SwiftUI

@MainActor
public enum AIStatusScenes {
    public static func menuBar(store: AppStateStore) -> some Scene {
        MenuBarExtra {
            PopoverView(store: store)
        } label: {
            Image(nsImage: StatusBarLabelRenderer.renderImage(store: store))
        }
        .menuBarExtraStyle(.window)
    }

    public static func settings(store: AppStateStore) -> some Scene {
        Settings {
            SettingsView(store: store)
        }
    }
}
