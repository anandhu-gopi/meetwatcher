import CoreText
import MeetCore
import SwiftUI

extension Color {
    static let ink = Color(hex: 0x0E1113)
    static let soft = Color(hex: 0x4A515C)
    static let interim = Color(hex: 0x68707D)
    static let surface = Color(hex: 0xF2F4F7)
    static let hairline = Color(hex: 0xE3E7EC)
    static let faint = Color(hex: 0xC9D0DA)
    static let dots = Color(hex: 0x1F4BFF)      // blue is only ever used for dots
    static let highlight = Color(hex: 0xE6ECFF)
    static let warn = Color(hex: 0x9A3A00)
    static let warnFill = Color(hex: 0xFFE9DB)

    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

/// Design fonts are used when their .ttf files are in the app, otherwise the iPhone's own.
enum AppFont {
    static func register() {
        let files = Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? []
        if !files.isEmpty { CTFontManagerRegisterFontURLs(files as CFArray, .process, true, nil) }
    }

    static func ui(_ size: CGFloat, _ weight: UIFont.Weight, mono: Bool = false, at type: DynamicTypeSize) -> UIFont {
        let family = mono ? "JetBrains Mono" : "Inclusive Sans"
        let base: UIFont
        if UIFont.familyNames.contains(family) {
            let hindi = UIFontDescriptor(fontAttributes: [.family: "Anek Devanagari", .traits: [UIFontDescriptor.TraitKey.weight: weight]])
            base = UIFont(descriptor: UIFontDescriptor(fontAttributes: [.family: family, .traits: [UIFontDescriptor.TraitKey.weight: weight], .cascadeList: [hindi]]), size: size)
        } else {
            base = mono ? .monospacedSystemFont(ofSize: size, weight: weight) : .systemFont(ofSize: size, weight: weight)
        }
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(type))
        return UIFontMetrics.default.scaledFont(for: base, compatibleWith: traits)
    }
}

private struct Typeface: ViewModifier {
    @Environment(\.dynamicTypeSize) private var type
    let size: CGFloat, weight: UIFont.Weight, mono: Bool, tracking: CGFloat

    func body(content: Content) -> some View {
        content.font(Font(AppFont.ui(size, weight, mono: mono, at: type))).tracking(tracking)
    }
}

extension View {
    func type(_ size: CGFloat, _ weight: UIFont.Weight = .regular, tracking: CGFloat = 0) -> some View {
        modifier(Typeface(size: size, weight: weight, mono: false, tracking: tracking))
    }
    func mono(_ size: CGFloat = 12, _ weight: UIFont.Weight = .regular) -> some View {
        modifier(Typeface(size: size, weight: weight, mono: true, tracking: 0))
    }
    func headline() -> some View {
        type(44, .semibold, tracking: -2).tightLines().fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
    }
    @ViewBuilder func tightLines() -> some View {
        if #available(iOS 26, *) { textRenderer(Unclipped()).lineHeight(.multiple(factor: 1)) }
        else if #available(iOS 18, *) { textRenderer(Unclipped()) }
        else { self }
    }
    func sectionTitle() -> some View { type(20, .semibold, tracking: -0.5).accessibilityAddTraits(.isHeader) }
}

/// Tight letter spacing pushes the last letter past the edge of the text, where it would be cut off.
@available(iOS 18, *)
private struct Unclipped: TextRenderer {
    var displayPadding: EdgeInsets { EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 6) }
    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout { context.draw(line) }
    }
}

struct BigButton: ButtonStyle {
    var quiet = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.type(18, .semibold, tracking: -0.3).foregroundStyle(quiet ? Color.ink : .white)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(quiet ? Color.surface : .ink, in: .rect(cornerRadius: 20))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

extension ShapeStyle where Self == Color {
    static var ink: Color { Color.ink }
    static var soft: Color { Color.soft }
    static var interim: Color { Color.interim }
    static var surface: Color { Color.surface }
    static var hairline: Color { Color.hairline }
    static var faint: Color { Color.faint }
    static var dots: Color { Color.dots }
    static var highlight: Color { Color.highlight }
    static var warn: Color { Color.warn }
    static var warnFill: Color { Color.warnFill }
}

/// Each voice is a small pattern of dots, so speakers are told apart by shape and not by colour.
struct Glyph: View {
    let speaker: Int

    private static let patterns: [(r: CGFloat, at: [(CGFloat, CGFloat)])] = [
        (6, [(8, 8)]),
        (3.5, [(4.5, 11.5), (11.5, 4.5)]),
        (3, [(8, 4), (4, 11.5), (12, 11.5)]),
        (3, [(4, 4.5), (12, 4.5), (4, 11.5), (12, 11.5)]),
        (2.4, [(3.4, 3.4), (12.6, 3.4), (8, 8), (3.4, 12.6), (12.6, 12.6)]),
        (2.2, [(4.5, 2.6), (11.5, 2.6), (4.5, 8), (11.5, 8), (4.5, 13.4), (11.5, 13.4)]),
    ]

    var body: some View {
        let p = Self.patterns[min(max(speaker, 0), Self.patterns.count - 1)]
        Path { path in
            for (x, y) in p.at { path.addEllipse(in: CGRect(x: x - p.r, y: y - p.r, width: p.r * 2, height: p.r * 2)) }
        }
        .fill(.dots).frame(width: 16, height: 16).accessibilityHidden(true)
    }
}

/// Marks something the app is not fully sure about. Tapping it lets the user listen, then say it is right.
struct CheckPill: View {
    let listen: () -> Void
    let confirm: () -> Void

    var body: some View {
        Menu {
            Button("Listen to this part", systemImage: "play.fill", action: listen)
            Button("It’s right", systemImage: "checkmark", action: confirm)
        } label: {
            Text("Check").type(14, .semibold).foregroundStyle(.warn)
                .padding(.horizontal, 10).padding(.vertical, 3)
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.warn, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0.1, 4])))
                .fixedSize()
                .contentShape(.rect.inset(by: -10))
        }
        .accessibilityLabel("Check: not fully sure about this")
    }
}

/// A quote that plays the moment it was said.
struct QuoteButton: View {
    let item: NoteItem
    let names: [String]
    let play: () -> Void

    var body: some View {
        Button(action: play) {
            HStack(spacing: 12) {
                if !item.isOwnWords(names: names) {
                    Text("“\(item.quote)”").type(16).foregroundStyle(.soft).multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(spacing: 7) {
                    Image(systemName: "play.fill").font(.system(size: 10))
                    Text(item.time.clock).mono()
                }.foregroundStyle(.ink).fixedSize()
            }
            .frame(minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Play from \(item.time.clock): \(item.quote)")
    }
}

/// Wraps children onto new lines, like words in a paragraph.
struct Flow: Layout {
    var spacing: CGFloat = 8

    private func place(_ views: Subviews, width: CGFloat) -> (frames: [CGRect], height: CGFloat) {
        var frames: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for v in views {
            let s = v.sizeThatFits(ProposedViewSize(width: width, height: nil))
            let w = min(s.width, width)
            if x > 0, x + w > width { x = 0; y += row + spacing; row = 0 }
            frames.append(CGRect(x: x, y: y, width: w, height: s.height))
            x += w + spacing
            row = max(row, s.height)
        }
        return (frames, y + row)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        return CGSize(width: width, height: place(subviews, width: width).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, f) in zip(subviews, place(subviews, width: bounds.width).frames) {
            v.place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY), proposal: ProposedViewSize(f.size))
        }
    }
}
