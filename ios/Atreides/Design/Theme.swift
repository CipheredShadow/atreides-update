import SwiftUI
import UIKit

/// The colors of the Folivai theme on Android: leaves on paper, with an amber accent.
enum Palette {
    static let background = Color(light: 0xFAF7EE, dark: 0x141812)
    static let card = Color(light: 0xF4F1E6, dark: 0x1B2019)
    static let text = Color(light: 0x1E1F18, dark: 0xE9E5D8)
    static let secondaryText = Color(light: 0x494B3F, dark: 0xC7C8B9)
    static let primary = Color(light: 0x2C6442, dark: 0x9BD3A9)
    static let onPrimary = Color(light: 0xFFFFFF, dark: 0x0B3820)
    static let selected = Color(light: 0xD3E5CF, dark: 0x2F4A37)
    static let accent = Color(light: 0x855600, dark: 0xF0BE6D)
    static let outline = Color(light: 0xCBCBBB, dark: 0x454A3F)
}

enum BookFont {
    static let regular = "Literata-Regular"
    static let semibold = "Literata-Semi600"
}

extension Font {
    static let pageTitle = Font.custom(BookFont.semibold, size: 30, relativeTo: .largeTitle)
    static let sectionTitle = Font.custom(BookFont.semibold, size: 20, relativeTo: .title3)
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(UIColor { $0.userInterfaceStyle == .dark ? UIColor(rgb: dark) : UIColor(rgb: light) })
    }
}

extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(
            red: CGFloat(rgb >> 16 & 0xFF) / 255,
            green: CGFloat(rgb >> 8 & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: 1
        )
    }
}

enum NavigationLook {
    static func apply() {
        let look = UINavigationBarAppearance()
        look.configureWithTransparentBackground()
        look.backgroundColor = UIColor(Palette.background)
        let color = UIColor(Palette.text)
        look.largeTitleTextAttributes = [.font: UIFont(name: BookFont.semibold, size: 32) as Any, .foregroundColor: color]
        look.titleTextAttributes = [.font: UIFont(name: BookFont.semibold, size: 17) as Any, .foregroundColor: color]
        UINavigationBar.appearance().standardAppearance = look
        UINavigationBar.appearance().scrollEdgeAppearance = look
        UINavigationBar.appearance().compactAppearance = look
    }
}

struct PrimaryButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(Palette.onPrimary)
            .padding(.horizontal, 20)
            .frame(minHeight: 44)
            .background(Palette.primary, in: Capsule())
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

struct Card: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 16))
    }
}

extension View {
    func card() -> some View { modifier(Card()) }
}
