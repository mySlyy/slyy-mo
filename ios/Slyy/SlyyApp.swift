import SwiftUI

@main
struct SlyyApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .tint(Palette.blue)
                // The palette is paper and ink; dark mode is not designed yet.
                .preferredColorScheme(.light)
                .onAppear { model.start() }
                .onChange(of: scenePhase) { phase in
                    if phase == .active { model.wake() }
                }
        }
    }
}

/// Slyy palette: paper, ink, one blue; square corners.
enum Palette {
    static let paper = Color(red: 0xF4 / 255, green: 0xF4 / 255, blue: 0xF2 / 255)
    static let ink = Color(red: 0x0A / 255, green: 0x0A / 255, blue: 0x0A / 255)
    static let muted = Color(red: 0x5C / 255, green: 0x5C / 255, blue: 0x5C / 255)
    static let line = Color(red: 0xE2 / 255, green: 0xE2 / 255, blue: 0xE2 / 255)
    static let blue = Color(red: 0x2B / 255, green: 0x3B / 255, blue: 0xFF / 255)
    static let danger = Color(red: 0xB4 / 255, green: 0x23 / 255, blue: 0x18 / 255)
}
