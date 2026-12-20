import AppKit
import SwiftUI

/// Central design tokens for the palette UI (see `docs/ui.md`). Colors are a single alpha ramp
/// mirrored per appearance, so the app follows the system between light and dark.
enum Theme {
    enum ChatMarkdown {
        static func styles(appearance: NSAppearance) -> String {
            var colors: [String: String] = [:]
            appearance.performAsCurrentDrawingAppearance {
                for (name, color) in ["text": NSColor.labelColor, "secondary": .secondaryLabelColor,
                    "link": .linkColor, "surface": .quaternaryLabelColor, "border": .separatorColor,
                    "selection": .selectedTextBackgroundColor, "blue": .systemBlue, "green": .systemGreen,
                    "orange": .systemOrange, "purple": .systemPurple, "red": .systemRed] {
                    let rgb = color.usingColorSpace(.sRGB) ?? color
                    colors[name] = "rgba(\(Int(rgb.redComponent * 255)),\(Int(rgb.greenComponent * 255)),\(Int(rgb.blueComponent * 255)),\(rgb.alphaComponent))"
                }
            }
            let variables = colors.sorted { $0.key < $1.key }.map { "--\($0.key):\($0.value);" }.joined()
            return """
                :root { \(variables) color-scheme: \(appearance.isDark ? "dark" : "light"); }
                * { box-sizing:border-box; }
                html,body { margin:0; padding:0; background:transparent; overflow:hidden; }
                body { font:13px/1.55 -apple-system,BlinkMacSystemFont,sans-serif; color:var(--text); overflow-wrap:anywhere; }
                article { display:flow-root; width:100%; }
                article>:first-child { margin-top:0; } article>:last-child { margin-bottom:0; }
                p,ul,ol,blockquote,pre,table,section { margin:0 0 10px; }
                a { color:var(--link); text-decoration:underline; cursor:pointer; }
                h1,h2,h3,h4,h5,h6 { line-height:1.3; margin:14px 0 8px; }
                h1 { font-size:21px; } h2 { font-size:18px; } h3 { font-size:15px; }
                h4,h5,h6 { font-size:13px; }
                ul,ol { padding-left:24px; } li>p { margin-bottom:4px; } li ul,li ol { margin:4px 0; }
                blockquote { margin-left:0; padding-left:12px; border-left:2px solid var(--border); color:var(--secondary); }
                code { font:12px/1.5 ui-monospace,SFMono-Regular,Menlo,monospace; background:var(--surface); border-radius:4px; padding:1px 4px; }
                pre { overflow-x:auto; white-space:pre; padding:10px; margin:0; }
                pre code { background:transparent; padding:0; overflow-wrap:normal; }
                .code-block { border-radius:9px; background:var(--surface); overflow:hidden; }
                .code-block header { display:flex; justify-content:space-between; align-items:center; padding:6px 10px; color:var(--secondary); font-size:11px; }
                button { color:var(--text); background:transparent; border:0; font:inherit; cursor:pointer; }
                table { display:block; overflow-x:auto; border-collapse:collapse; max-width:100%; }
                td,th { padding:6px 10px; border:1px solid var(--border); min-width:65px; }
                th { font-weight:600; } hr { border:0; border-top:1px solid var(--border); margin:12px 0; }
                .task-list-item { list-style:none; } input { accent-color:var(--link); }
                .math,.katex-display,.diagram { overflow-x:auto; max-width:100%; }
                .diagram svg { max-width:100%; height:auto; } .diagram:empty { display:none; }
                .hljs-keyword,.hljs-selector-tag,.hljs-literal { color:var(--purple); }
                .hljs-string,.hljs-attr { color:var(--green); } .hljs-number,.hljs-symbol { color:var(--orange); }
                .hljs-comment { color:var(--secondary); } .hljs-title,.hljs-built_in,.hljs-type { color:var(--blue); }
                .hljs-deletion { color:var(--red); } .hljs-addition { color:var(--green); }
                ::selection { background:var(--selection); }
                """
        }
    }

    enum QuickTranslate {
        static var focusedWord: NSColor { .labelColor }
        static var unfocusedWord: NSColor { .secondaryLabelColor }
        static let revealDuration: TimeInterval = 0.20
        static let replaceDuration: TimeInterval = 0.18
        static let revealOffset: CGFloat = 6
        static let width: CGFloat = 320
        static let maxHeight: CGFloat = 320
        static let fontSize: CGFloat = 14
    }

    enum QuickAI {
        static let revealDuration: TimeInterval = 0.22
        static let dismissDuration: TimeInterval = 0.14
        static let expandDuration: TimeInterval = 0.30
        // The floating surface is dark whatever the system is; native text and glass follow this, not the desktop.
        static var appearance: NSAppearance? { NSAppearance(named: .darkAqua) }

        static func backdrop(isExpanded: Bool) -> LinearGradient {
            let stops: [Gradient.Stop] = isExpanded ? [
                .init(color: Colors.quickAIBackdrop, location: 0),
                .init(color: Colors.quickAIBackdrop.opacity(0.98), location: 0.55),
                .init(color: Colors.quickAIBackdrop.opacity(0.82), location: 0.78),
                .init(color: Colors.quickAIBackdropLower, location: 0.9),
                .init(color: Colors.quickAIBackdropBottom, location: 1),
            ] : [
                .init(color: Colors.quickAIBackdrop, location: 0),
                .init(color: Colors.quickAIBackdropBottom, location: 1),
            ]
            return LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
        }
    }

    enum Animation {
        static let quick: TimeInterval = 0.14
        static let pageSwitch: TimeInterval = 0.16
    }

    enum Opacity {
        static let schedulePast: Double = 0.45
        static let scheduleUnmatched: Double = 0.12
    }

    enum AICommandEditor {
        static let width: CGFloat = 560
        static let promptHeight: CGFloat = 200
        static let iconSize: CGFloat = 52
        static let symbolCellSize: CGFloat = 36
        static let iconPickerWidth: CGFloat = 288
    }

    enum Spacing {
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let sm: CGFloat = 6
        static let md: CGFloat = 8
        static let lg: CGFloat = 10
        static let xl: CGFloat = 12
        static let xxl: CGFloat = 20
        /// Calculator answer card's roomier vertical breathing room.
        static let xxxl: CGFloat = 28
        /// Gap under a category header before its first row; shared by every palette list's `SectionHeader` (launcher, clipboard, emoji, calculator history).
        static let sectionHeaderBottom: CGFloat = 4
        /// Space above a category header (every header except the list's first), which reads as bottom padding closing the previous section — shared by every palette list.
        static let sectionSpacing: CGFloat = 12
    }

    enum Radius {
        static let panel: CGFloat = 26
        /// Any transparent plugin window's own corner — Notes and the screenshot editor.
        static let window: CGFloat = 20
        static let row: CGFloat = 10
        static let menu: CGFloat = 6
        /// Hover highlight behind a popover menu row.
        static let menuRow: CGFloat = 10
        static let menuPanel: CGFloat = 16
        static let thumbnail: CGFloat = 6
        static let card: CGFloat = 10
        static let keyCap: CGFloat = 6
        /// Settings shortcut-recorder keycap — smaller than the palette's `keyCap` chip.
        static let recorderKeyCap: CGFloat = 4
        /// The user chat bubble — rounder than a row, iMessage-adjacent.
        static let chatBubble: CGFloat = 14
        /// A note's todo box. Small enough that anything rounder reads as a circle, not a checkbox.
        static let noteCheckbox: CGFloat = 4
    }

    enum Size {
        static let scheduleDetailTitle: CGFloat = 28
        static let scheduleDetailInformationFraction: CGFloat = 0.48
        /// Cut to the widgets strip: five `launcherDashboardHeight` squares, the four gaps between
        /// them, and the launcher list's own horizontal inset on both sides. Derived rather than
        /// written out, so resizing a card or seating a sixth widget moves the window with it.
        static let panelWidth: CGFloat =
            5 * launcherDashboardHeight + 4 * Theme.Spacing.md + 2 * Theme.Spacing.md
        static let panelHeight: CGFloat = 475
        /// Fraction of the active screen's visible height between the top of the visible area and the palette's top edge; the window grows downward from this edge (Spotlight-style upper placement).
        static let paletteTopMarginFraction: CGFloat = 0.18
        static let headerHeight: CGFloat = 44
        /// Fixed slot for the header leading glyph (mode icon on a Tab-cycle mode, back chevron on a sub-screen) so the search field starts at the same x in every mode — glyphs have different intrinsic widths (chevron 14, magnifyingglass 22). Sized to the magnifyingglass so the launcher spacing is unchanged.
        static let headerIconSlot: CGFloat = 22
        /// Vertical breathing room above the search row.
        static let headerPadding: CGFloat = 10
        /// Gap between the floating header and the top of the results below it, applied as the top `safeAreaInset` spacing. Deliberately not folded into `headerHeight`, which also sizes the header's own row.
        static let headerContentGap: CGFloat = 10
        static let quickAIWidth: CGFloat = (panelWidth / 3).rounded()
        /// The compact composer, before the first send; the expanded chat keeps `quickAIWidth * 2`.
        static let quickAICompactWidth: CGFloat = (quickAIWidth * 1.5).rounded()
        static let quickAIComposerHeight: CGFloat = 32
        static let quickAIHeaderHeight: CGFloat = noteGlassButton + Theme.Spacing.xl + Theme.Spacing.md
        static let quickAIInitialTranscriptHeight: CGFloat = 120
        static let bottomBarHeight: CGFloat = 52
        static let rowIcon: CGFloat = 24
        static let backgroundTaskProgressWidth: CGFloat = 96
        /// `RingLoader` beside a settings row's controls, sized like a small system spinner.
        static let ringLoaderSmall: CGFloat = 16
        /// `RingLoader` standing in for a status view's headline glyph, sized like a large spinner.
        static let ringLoaderLarge: CGFloat = 32
        static let keyCap: CGFloat = 18
        /// Settings shortcut-recorder keycap — smaller than the palette's `keyCap` chip.
        static let recorderKeyCap: CGFloat = 16
        // Shared fixed width keeps empty, recording and bound fields aligned without layout shifts.
        static let shortcutRowControl: CGFloat = 120
        /// Artwork slot of a Settings ▸ Shortcuts row. The summon rows have no icon and reserve it empty, so every name starts at one x.
        static let shortcutRowIcon: CGFloat = 22
        /// The visibility checkbox's column, measured at its intrinsic 16pt. Reserved on rows without one, so the recorder column never shifts.
        static let shortcutVisibilityControl: CGFloat = 16
        static let scheduleHourHeight: CGFloat = 36
        static let scheduleToolbarHeight: CGFloat = 30
        static let scheduleHeaderControlHeight: CGFloat = 32
        static let scheduleTimeGutter: CGFloat = 40
        static let scheduleAllDayHeight: CGFloat = 38
        static let clipboardListWidth: CGFloat = 290
        static let emojiCell: CGFloat = 56
        /// Empty-launcher dashboard cards share one compact height; the analog clock card is this square.
        static let launcherDashboardHeight: CGFloat = 116
        static let menuWidth: CGFloat = 276
        /// Square slot for a popover-menu row's leading glyph. 20 (not the 16 the artwork suggests) because an `IconCache` app icon only paints ~85% of its canvas: at 20 its visible artwork is 17pt, matching the 17–18pt a `.body` SF Symbol renders at, so symbol and app-icon rows read the same size.
        static let menuIcon: CGFloat = 20
        /// Settings window: wider content area keeps descriptive row text readable beside trailing controls.
        static let settingsWindowWidth: CGFloat = 860
        static let settingsWindowHeight: CGFloat = 550
        /// Settings sidebar column width. Sized to the longest entry rather than rounded: "Window
        /// Management" renders 131pt in `rowTitle`, and the row's 22pt tile, its `lg` gap and the two
        /// `md` insets on both the row and the column add 64, so 195 is the floor. 208 leaves a
        /// couple of characters of headroom for the next plugin name.
        static let settingsSidebar: CGFloat = 208
        /// Small icon used in setting rows. Settings rows themselves are glyph-free; this sizes the
        /// per-item artwork a few rows still carry (a quicklink's favicon, a command's kind glyph).
        static let settingsRowIcon: CGFloat = 20
        static let textReplacementPrefixFieldWidth: CGFloat = 80
        static let textReplacementEditorWidth: CGFloat = 480
        static let textReplacementEditorHeight: CGFloat = 120
        static let worldClockCityPickerWidth: CGFloat = 320
        static let worldClockMapAspect: CGFloat = 6
        static let worldClockMapMarker: CGFloat = 6
        static let worldClockMapLabel: CGFloat = 10
        static let worldClockCityPickerHeight: CGFloat = 360
        static let noteWindowWidth: CGFloat = 440
        static let noteWindowHeight: CGFloat = 360
        static let noteWindowMinimumWidth: CGFloat = 360
        static let noteWindowMinimumHeight: CGFloat = 180
        static let noteToolbarHeight: CGFloat = 48
        static let noteGlassButton: CGFloat = 24
        static let noteEmojiFont: CGFloat = 14.4
        // Keep a generous hit target even though the emoji itself is small.
        static let noteEmojiMarker: CGFloat = 32
        static let noteDot: CGFloat = 5
        static let noteDotSelected: CGFloat = 8
        static let noteToolbarTitleInset: CGFloat = 80
        /// Little state indicator dot next to a settings row title (Hyper Key active/needs-permission).
        static let statusDot: CGFloat = 6
        /// Gap between the bottom of the visible screen and the command HUD, clearing the Dock.
        static let hudBottomMargin: CGFloat = 120
        /// The in-palette confirmation card's width cap.
        static let confirmationWidth: CGFloat = 380
        /// Minimum empty space to a user chat bubble's left, so it reads as a bubble, not a bar.
        static let chatBubbleInset: CGFloat = 120
    }

    /// System text styles (not hardcoded sizes) so the UI honors Dynamic Type.
    enum Typography {
        static let searchField = Font.system(size: 20, weight: .regular)
        static let headerIcon = Font.system(size: 18, weight: .medium)
        static let rowTitle = Font.body
        static let rowTrailing = Font.callout
        static let sectionHeader = Font.subheadline.weight(.medium)
        /// The big value line on the calculator answer card (both source and target sides).
        static let calcResult = Font.title
        static let keyCap = Font.caption
        static let bar = Font.callout.weight(.medium)
        static let menuRow = Font.body
        static let menuShortcut = Font.callout
        static let menuIcon = Font.body
        /// AI Chat reply Markdown. Headings stay close to body size — the palette is a quick-answer
        /// surface, so a `#` should read as emphasis, not as a document title.
        static let chatHeading = Font.title3.weight(.semibold)
        static let chatSubheading = Font.headline
        static let chatMinorHeading = Font.body.weight(.semibold)
        static let chatCode = Font.system(.callout, design: .monospaced)
        static let chatInlineCode = Font.system(.body, design: .monospaced)
    }

    /// One alpha ramp, mirrored per appearance: white over the dark surface, black over the light one.
    /// Black at the same alpha reads heavier than white, so the light stops are not a straight flip.
    enum Colors {
        /// The scrim laid over the behind-window material to make the panel surface. Dark dims it;
        /// light brightens it, so both keep the desktop showing through rather than turning opaque.
        static let panelScrim = adaptive(dark: .black.opacity(0.40), light: .white.opacity(0.55))
        static let worldClockOcean = adaptive(dark: .black.opacity(0.35), light: .white.opacity(0.45))
        static let worldClockLand = adaptive(dark: .white.opacity(0.24), light: .black.opacity(0.18))
        static let worldClockNight = adaptive(dark: .black.opacity(0.55), light: .black.opacity(0.12))
        /// Selection fill: a soft neutral translucent layer shared by launcher and clipboard so both lists look identical.
        static let selection = adaptive(dark: .white.opacity(0.10), light: .black.opacity(0.08))
        /// Mouse hover — a fainter layer that follows the cursor, visually distinct from selection.
        static let rowHover = adaptive(dark: .white.opacity(0.05), light: .black.opacity(0.04))
        static let menuHover = adaptive(dark: .white.opacity(0.10), light: .black.opacity(0.08))
        static let separator = adaptive(dark: .white.opacity(0.10), light: .black.opacity(0.12))
        /// Small control surfaces: kbd chips, glyph tiles.
        static let controlSurface = adaptive(dark: .white.opacity(0.10), light: .black.opacity(0.08))
        /// Control borders: outlined kbd chips.
        static let border = adaptive(dark: .white.opacity(0.20), light: .black.opacity(0.18))
        static let textSecondary = adaptive(dark: .white.opacity(0.60), light: .black.opacity(0.62))
        static let textTertiary = adaptive(dark: .white.opacity(0.40), light: .black.opacity(0.42))
        /// Settings grouped "card": a faint raised surface whose hairline border doubles as the inset row divider.
        static let cardFill = adaptive(dark: .white.opacity(0.05), light: .black.opacity(0.035))
        static let cardStroke = adaptive(dark: .white.opacity(0.10), light: .black.opacity(0.10))
        /// Placeholder tile held while a row's icon decodes, and the Onboarding surface glow.
        static let surfaceGlow = adaptive(dark: .white.opacity(0.06), light: .black.opacity(0.05))
        /// Tint layered into the Liquid Glass floating controls (action group + menu circle) so the
        /// glass reads frosted rather than clear. White in both appearances — it brightens the glass,
        /// and a dark tint over light glass would read as a shadow instead of frost.
        static let glassFrost = adaptive(dark: .white.opacity(0.05), light: .white.opacity(0.30))
        // Quick AI is pinned to its dark surface, so each of its tokens carries one stop for both appearances.
        static let quickAIUserBubble = adaptive(dark: .white, light: .white)
        static let quickAIUserText = adaptive(dark: .black, light: .black)
        static let quickAIUserSecondaryText = adaptive(dark: .black.opacity(0.62), light: .black.opacity(0.62))
        static let quickAIControlTint = adaptive(dark: .white.opacity(0.16), light: .white.opacity(0.16))
        static let quickAIHistorySelectionFill = adaptive(dark: .white.opacity(0.22), light: .white.opacity(0.22))
        static let quickAIHistorySelectionBorder = adaptive(dark: .white.opacity(0.70), light: .white.opacity(0.70))
        static let quickAIBackdrop = adaptive(dark: .black, light: .black)
        static let quickAIBackdropLower = adaptive(dark: .black.opacity(0.55), light: .black.opacity(0.55))
        static let quickAIBackdropBottom = adaptive(dark: .black.opacity(0.35), light: .black.opacity(0.35))
        // Opaque neutral gray keeps the capture boundary visible against black in either appearance.
        static let screenshotSelectionBorder = adaptive(
            dark: Color(white: 0.72), light: Color(white: 0.42))
        /// One 8-bit alpha step keeps the full-screen capture panel mouse-hittable without perceptibly dimming the display.
        static let screenshotHitSurface = adaptive(
            dark: .black.opacity(1.0 / 255.0), light: .black.opacity(1.0 / 255.0))
        /// Fills the selected region so its extent reads without obscuring the source; it follows the border's appearance so both halves of the affordance stay one surface.
        static let screenshotSelectionOverlay = adaptive(
            dark: .white.opacity(0.05), light: .black.opacity(0.05))
        /// The live W×H readout beside a drag: a dark pill with light digits reads over any captured content in either appearance.
        static let screenshotSizeLabelBackground = adaptive(
            dark: .black.opacity(0.65), light: .black.opacity(0.65))
        static let screenshotSizeLabelText = adaptive(dark: .white, light: .white)
        /// The OCR pointer paints the camera's lens and flash out in its body black and sets a white "Aa" there, in both appearances.
        static let screenshotCursorBody = adaptive(dark: .black, light: .black)
        static let screenshotCursorGlyph = adaptive(dark: .white, light: .white)
        /// The Notes tint ramp. Each tint keeps its own pair of stops rather than one color at two
        /// alphas: a hue that reads right over the dark window material turns muddy over the light
        /// one, so the light stop is the deeper, less luminous version of the same color.
        static func noteTintAccent(_ tint: NoteTint) -> Color {
            adaptive(dark: darkNoteTint(tint), light: lightNoteTint(tint))
        }

        /// The film the tint lays over the Note window, above `panelScrim`. It is deliberately not
        /// attenuated by Window Transparency: transparency dissolves the scrim, and a tint that
        /// dissolved with it would leave the most see-through windows the least identifiable.
        static func noteTintWash(_ tint: NoteTint) -> Color {
            adaptive(dark: darkNoteTint(tint).opacity(0.24), light: lightNoteTint(tint).opacity(0.16))
        }

        // Lined Paper's untinted page, rules and margin: Clackety Clack's paper stops, opaque in both appearances.
        static let notePaperBackground = adaptive(
            dark: Color(.sRGB, red: 41 / 255, green: 41 / 255, blue: 41 / 255),
            light: Color(.sRGB, red: 1, green: 1, blue: 1))
        static let notePaperRule = adaptive(
            dark: Color(.sRGB, red: 67 / 255, green: 67 / 255, blue: 67 / 255),
            light: Color(.sRGB, red: 187 / 255, green: 221 / 255, blue: 248 / 255))
        static let notePaperMargin = adaptive(
            dark: Color(.sRGB, red: 92 / 255, green: 69 / 255, blue: 76 / 255),
            light: Color(.sRGB, red: 239 / 255, green: 165 / 255, blue: 171 / 255))
        /// A tinted Note keeps its tint surface, so its rules are a neutral hairline that reads over any wash.
        static let notePaperTintedRule = adaptive(dark: .white.opacity(0.14), light: .black.opacity(0.12))
        /// A tinted Note's margin wears its own tint, as paper's red margin wears red.
        static func notePaperTintedMargin(_ tint: NoteTint) -> Color {
            adaptive(dark: darkNoteTint(tint).opacity(0.55), light: lightNoteTint(tint).opacity(0.55))
        }

        private static func darkNoteTint(_ tint: NoteTint) -> Color {
            switch tint {
            case .red: Color(red: 1.00, green: 0.42, blue: 0.42)
            case .orange: Color(red: 1.00, green: 0.62, blue: 0.31)
            case .yellow: Color(red: 1.00, green: 0.83, blue: 0.35)
            case .green: Color(red: 0.45, green: 0.83, blue: 0.47)
            case .mint: Color(red: 0.36, green: 0.85, blue: 0.78)
            case .blue: Color(red: 0.40, green: 0.68, blue: 1.00)
            case .purple: Color(red: 0.70, green: 0.55, blue: 1.00)
            case .pink: Color(red: 1.00, green: 0.51, blue: 0.72)
            case .graphite: Color(red: 0.62, green: 0.65, blue: 0.70)
            }
        }

        private static func lightNoteTint(_ tint: NoteTint) -> Color {
            switch tint {
            case .red: Color(red: 0.85, green: 0.22, blue: 0.24)
            case .orange: Color(red: 0.85, green: 0.45, blue: 0.09)
            case .yellow: Color(red: 0.76, green: 0.58, blue: 0.05)
            case .green: Color(red: 0.20, green: 0.60, blue: 0.27)
            case .mint: Color(red: 0.10, green: 0.60, blue: 0.55)
            case .blue: Color(red: 0.11, green: 0.44, blue: 0.85)
            case .purple: Color(red: 0.47, green: 0.31, blue: 0.85)
            case .pink: Color(red: 0.83, green: 0.26, blue: 0.50)
            case .graphite: Color(red: 0.36, green: 0.39, blue: 0.44)
            }
        }

        /// The violet of the app mark. The one hue in the system: the About support callout's tint and the dashboard clock's second hand.
        static let brand = Color(red: 0.525, green: 0.231, blue: 1.0)

        /// Resolved per appearance by AppKit, so every call site stays a plain `Color` and the whole
        /// app follows the system without a single `colorScheme` check in a view body.
        private static func adaptive(dark: Color, light: Color) -> Color {
            Color(nsColor: NSColor(name: nil) { NSColor($0.isDark ? dark : light) })
        }
    }
}

extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}

/// A single keycap chip: `.outline` for hotkey hints on rows, `.filled` for footer shortcuts.
struct KeyCapChip: View {
    enum Style {
        case outline
        case filled
    }

    let text: String
    var style: Style = .filled

    /// "↵" is absent from SF Pro and falls back to Lucida Grande UI, which seats it 1.1pt higher in the line box than the SF caps — visibly top-heavy in a chip. Nudging via `offset` is render-only, so the chip keeps the same footprint as every other cap.
    private static let returnGlyphDrop: CGFloat = 1.1

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.keyCap, style: .continuous)
        Text(text)
            .font(Theme.Typography.keyCap)
            .foregroundStyle(Theme.Colors.textSecondary)
            .offset(y: text == "↵" ? Self.returnGlyphDrop : 0)
            .padding(.horizontal, Theme.Spacing.xs)
            .frame(minWidth: Theme.Size.keyCap, minHeight: Theme.Size.keyCap)
            .background {
                switch style {
                case .filled: shape.fill(Theme.Colors.controlSurface)
                case .outline: shape.strokeBorder(Theme.Colors.border, lineWidth: 1)
                }
            }
    }
}

extension View {
    /// A floating Liquid Glass control surface (action group + menu button), interactive for native lensing with a whitish frost tint so it reads brighter than clear glass.
    func frosted(in shape: some Shape) -> some View {
        glassEffect(.regular.interactive().tint(Theme.Colors.glassFrost), in: shape)
            .tint(.clear)
    }
}
