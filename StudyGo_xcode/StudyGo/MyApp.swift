import SwiftData
import CoreText
import SwiftUI

@main struct MyApp: App {
    init() {
        for name in ["Inter-Regular", "Inter-Bold"] {
            if let url = Bundle.main.url(forResource: name, withExtension: "otf") {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            AppRootView()
        }
    }
}
