import OpenRUM
#if canImport(SwiftUI)
import SwiftUI

public struct OpenRUMScreenModifier: ViewModifier {
    private let route: String
    private let title: String?

    public init(route: String, title: String? = nil) {
        self.route = route
        self.title = title
    }

    public func body(content: Content) -> some View {
        content.onAppear {
            OpenRUM.setScreen(route, title: title)
        }
    }
}

public extension View {
    func openrumScreen(_ route: String, title: String? = nil) -> some View {
        modifier(OpenRUMScreenModifier(route: route, title: title))
    }
}
#endif
