import SwiftUI

/// Rounded tile with a medium-weight glyph; neutral surface and ink by default.
struct IconTile: View {
    let systemName: String
    let size: CGFloat
    var font: Font = .title2
    var radius: CGFloat = AppRadius.control
    var background: Color = .appSecondarySurface
    var glyph: Color = .appInk

    init(_ systemName: String, size: CGFloat, font: Font = .title2, radius: CGFloat = AppRadius.control,
         background: Color = .appSecondarySurface, glyph: Color = .appInk) {
        self.systemName = systemName
        self.size = size
        self.font = font
        self.radius = radius
        self.background = background
        self.glyph = glyph
    }

    var body: some View {
        Image(systemName: systemName)
            .font(font)
            .fontWeight(.medium)
            .foregroundStyle(glyph)
            .frame(width: size, height: size)
            .background(background, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .accessibilityHidden(true)
    }
}
