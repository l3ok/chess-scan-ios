import SwiftUI
import ChessScanCore

extension Color {
    /// 0xAARRGGBB
    init(argb: UInt32) {
        self.init(.sRGB, red: Double((argb >> 16) & 255) / 255, green: Double((argb >> 8) & 255) / 255, blue: Double(argb & 255) / 255, opacity: Double((argb >> 24) & 255) / 255)
    }
}

/// Colours used by the whole app. One value per palette and light/dark appearance.
struct AppTheme {
    let boardLight: Color, boardDark: Color
    let primary: Color, onPrimary: Color, secondary: Color
    let background: Color, surfaceVariant: Color, secondaryContainer: Color, primaryContainer: Color
    let errorContainer: Color, error: Color, onSurface: Color

    static let lastMoveTint = Color(argb: 0x66F6F669)
    static let selectedTint = Color(argb: 0x99F6F669)
    static let suspectTint = Color(argb: 0x99FFC107)
    static let checkTint = Color(argb: 0xCCE53935)

    /// Colours of the five suggested moves, best first: used for arrows, badges and list rows.
    static let lineColors: [Color] = [0xFF2E9E4F, 0xFF2F80ED, 0xFFF2994A, 0xFF9B51E0, 0xFFE0457B].map { Color(argb: UInt32($0)) }

    private struct Spec {
        let boardLight: UInt32, boardDark: UInt32
        let lp: UInt32, lSec: UInt32, lBg: UInt32, lVar: UInt32
        let dp: UInt32, dOn: UInt32, dSec: UInt32, dBg: UInt32, dVar: UInt32
    }

    private static let specs: [Palette: Spec] = [
        .green: Spec(boardLight: 0xFFEEEED2, boardDark: 0xFF769656, lp: 0xFF2E6B3A, lSec: 0xFF52634F, lBg: 0xFFF6F7F2, lVar: 0xFFE1E8DC, dp: 0xFF8FD39A, dOn: 0xFF00390F, dSec: 0xFFB8CCB1, dBg: 0xFF151A15, dVar: 0xFF2B352B),
        .blue: Spec(boardLight: 0xFFDEE3E6, boardDark: 0xFF8CA2AD, lp: 0xFF2B5C8A, lSec: 0xFF4F606E, lBg: 0xFFF3F6F9, lVar: 0xFFDDE5EC, dp: 0xFF9CC8F2, dOn: 0xFF00315A, dSec: 0xFFB5C6D4, dBg: 0xFF11171D, dVar: 0xFF27323C),
        .wood: Spec(boardLight: 0xFFF0D9B5, boardDark: 0xFFB58863, lp: 0xFF8B4A1F, lSec: 0xFF6B5A48, lBg: 0xFFFAF5EE, lVar: 0xFFEADFD0, dp: 0xFFE8B48A, dOn: 0xFF4A2100, dSec: 0xFFD2C0AB, dBg: 0xFF1C1612, dVar: 0xFF372D25),
        .purple: Spec(boardLight: 0xFFE8E0F0, boardDark: 0xFF8E75B2, lp: 0xFF5B3F8C, lSec: 0xFF63597A, lBg: 0xFFF8F6FB, lVar: 0xFFE6E0EF, dp: 0xFFCDB5F5, dOn: 0xFF2F1560, dSec: 0xFFCBC2DC, dBg: 0xFF17141C, dVar: 0xFF2D2837),
        .mono: Spec(boardLight: 0xFFE6E6E6, boardDark: 0xFF8A8A8A, lp: 0xFF303030, lSec: 0xFF5A5A5A, lBg: 0xFFF6F6F6, lVar: 0xFFE2E2E2, dp: 0xFFD0D0D0, dOn: 0xFF1E1E1E, dSec: 0xFFBDBDBD, dBg: 0xFF121212, dVar: 0xFF2A2A2A),
    ]

    private static func mix(_ a: UInt32, _ b: UInt32, _ t: Double) -> Color {
        func ch(_ s: UInt32) -> Double { Double(s) }
        let r = ch((a >> 16) & 255) * (1 - t) + ch((b >> 16) & 255) * t
        let g = ch((a >> 8) & 255) * (1 - t) + ch((b >> 8) & 255) * t
        let bl = ch(a & 255) * (1 - t) + ch(b & 255) * t
        return Color(.sRGB, red: r / 255, green: g / 255, blue: bl / 255, opacity: 1)
    }

    static func make(_ palette: Palette, dark: Bool) -> AppTheme {
        let s = specs[palette]!
        if dark {
            return AppTheme(boardLight: Color(argb: s.boardLight), boardDark: Color(argb: s.boardDark), primary: Color(argb: s.dp), onPrimary: Color(argb: s.dOn),
                            secondary: Color(argb: s.dSec), background: Color(argb: s.dBg), surfaceVariant: Color(argb: s.dVar), secondaryContainer: Color(argb: s.dVar),
                            primaryContainer: mix(s.boardDark, 0xFF000000, 0.45), errorContainer: Color(argb: 0xFF5C2B2B), error: Color(argb: 0xFFFFB4AB), onSurface: .white)
        }
        return AppTheme(boardLight: Color(argb: s.boardLight), boardDark: Color(argb: s.boardDark), primary: Color(argb: s.lp), onPrimary: .white,
                        secondary: Color(argb: s.lSec), background: Color(argb: s.lBg), surfaceVariant: Color(argb: s.lVar), secondaryContainer: Color(argb: s.lVar),
                        primaryContainer: mix(s.boardDark, 0xFFFFFFFF, 0.55), errorContainer: Color(argb: 0xFFF9DEDC), error: Color(argb: 0xFFB3261E), onSurface: Color(argb: 0xFF1B1B1B))
    }
}

private struct ThemeKey: EnvironmentKey { static let defaultValue = AppTheme.make(.green, dark: false) }
extension EnvironmentValues { var chessTheme: AppTheme { get { self[ThemeKey.self] } set { self[ThemeKey.self] = newValue } } }

/// Applies the user's palette and light/dark choice to everything inside.
struct ThemedRoot<Content: View>: View {
    let settings: AppSettings
    @Environment(\.colorScheme) private var system
    let content: Content
    init(settings: AppSettings, @ViewBuilder content: () -> Content) { self.settings = settings; self.content = content() }
    var body: some View {
        let dark: Bool
        switch settings.themeMode { case .system: dark = system == .dark; case .light: dark = false; case .dark: dark = true }
        let t = AppTheme.make(settings.palette, dark: dark)
        let scheme: ColorScheme? = settings.themeMode == .system ? nil : (dark ? ColorScheme.dark : ColorScheme.light)
        return ZStack { t.background.ignoresSafeArea(); content }
            .environment(\.chessTheme, t)
            .tint(t.primary)
            .foregroundColor(t.onSurface)
            .preferredColorScheme(scheme)
    }
}

/// A rounded panel (the Learn / Train / Online boxes).
struct Panel<Content: View>: View {
    @Environment(\.chessTheme) private var theme
    var color: KeyPath<AppTheme, Color> = \.secondaryContainer
    let content: Content
    init(color: KeyPath<AppTheme, Color> = \.secondaryContainer, @ViewBuilder content: () -> Content) { self.color = color; self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(theme[keyPath: color]).clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

/// A selectable pill, like Material's filter chip.
struct Chip: View {
    @Environment(\.chessTheme) private var theme
    let label: String, selected: Bool, action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(label).font(.subheadline).lineLimit(1).padding(.horizontal, 12).padding(.vertical, 7)
                .background(selected ? theme.primaryContainer : Color.clear)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? Color.clear : theme.secondary.opacity(0.5), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain)
    }
}

/// Filled (primary) and tonal buttons.
struct ActionButton: View {
    @Environment(\.chessTheme) private var theme
    @Environment(\.isEnabled) private var enabled
    let title: String; var prominent = true; let action: () -> Void
    init(_ title: String, prominent: Bool = true, action: @escaping () -> Void) { self.title = title; self.prominent = prominent; self.action = action }
    var body: some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 14).padding(.vertical, 9).frame(minWidth: 44)
                .background(prominent ? theme.primary : theme.primary.opacity(0.14))
                .foregroundColor(prominent ? theme.onPrimary : theme.primary)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .opacity(enabled ? 1 : 0.4)
        }.buttonStyle(.plain)
    }
}

struct SmallText: View {
    @Environment(\.chessTheme) private var theme
    let text: String; var secondary = true
    init(_ text: String, secondary: Bool = true) { self.text = text; self.secondary = secondary }
    var body: some View { Text(text).font(.footnote).foregroundColor(secondary ? theme.secondary : theme.onSurface).fixedSize(horizontal: false, vertical: true) }
}
