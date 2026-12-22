#if canImport(SwiftUI)
import SwiftUI

package enum TeaTheme {
    package static let red = adaptive((0.57, 0.19, 0.20), (0.98, 0.61, 0.58))
    static let fill = adaptive((0.57, 0.19, 0.20), (0.68, 0.26, 0.27))
    static let card = adaptive((1, 1, 1), (0.16, 0.15, 0.16))
    package static let background = adaptive((0.96, 0.95, 0.94), (0.09, 0.08, 0.09))
    package static let ink = adaptive((0.19, 0.18, 0.18), (0.96, 0.94, 0.92))
    package static let line = Color.primary.opacity(0.08)

    private typealias RGB = (CGFloat, CGFloat, CGFloat)
    private static func adaptive(_ light: RGB, _ dark: RGB) -> Color {
        #if os(iOS)
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
        })
        #else
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
        })
        #endif
    }
}

package struct TeaCardStyle: GroupBoxStyle {
    package init() {}
    package func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            configuration.label.font(.subheadline.weight(.semibold))
                .foregroundStyle(TeaTheme.ink)
            configuration.content.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(18)
        .background(TeaTheme.card, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(TeaTheme.line, lineWidth: 1))
    }
}

package struct TeaBrandHeader: View {
    package init() {}
    package var body: some View {
        HStack(spacing: 16) {
            Image(systemName: "cup.and.saucer.fill")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(TeaTheme.red)
                .frame(width: 64, height: 64)
                .background(TeaTheme.card, in: RoundedRectangle(cornerRadius: 22))
            VStack(alignment: .leading, spacing: 5) {
                Text("晚安茶").font(.largeTitle.weight(.semibold))
                Text("一杯茶的时间，慢慢安静下来。")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }.padding(.vertical, 16)
    }
}

package struct TeaSurface: ViewModifier {
    package init() {}
    package func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(TeaTheme.background)
            #if os(iOS)
            .toolbarBackground(TeaTheme.background, for: .navigationBar)
            #endif
    }
}
#endif
