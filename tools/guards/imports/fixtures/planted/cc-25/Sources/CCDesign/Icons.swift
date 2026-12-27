import CCTokens
import SwiftUI

public struct CCIconView: View {
    let icon: CCIcon

    public init(_ icon: CCIcon) {
        self.icon = icon
    }

    public var body: some View { Text(icon.rawValue) }
}
