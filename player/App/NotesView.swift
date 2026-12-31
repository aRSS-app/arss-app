import SwiftUI

/// An episode's show notes, to scroll through. On the back of the cover, or as a page of its own with the title too.
struct NotesView: View {
    let model: AppModel
    let episode: Episode
    let colour: ShowColour
    let isPage: Bool
    var isShowing = true
    /// Called with a time in the episode when one is tapped.
    let jump: (Double) -> Void
    @State private var notes: ShowNotes?

    var body: some View {
        // Empty until they're read, which is usually too quick to notice.
        NotesText(notes: notes, title: isPage ? episode.title : nil, details: details, colour: colour, topInset: isPage ? 40 : 76, isShowing: isShowing, jump: jump)
            .overlay(alignment: .top) {
                // Stops the text running into the clock on the player, or the handle on a page.
                LinearGradient(stops: [.init(color: Color(colour), location: 0.75), .init(color: Color(colour).opacity(0), location: 1)], startPoint: .top, endPoint: .bottom)
                    .frame(height: isPage ? 32 : 72)
                    .allowsHitTesting(false)
            }
            .ignoresSafeArea(edges: .bottom)
            .task(id: episode.id) { notes = await model.notes(for: episode) }
    }

    private var details: String {
        let length = episode.duration > 0 ? Duration.seconds(max(60, episode.duration)).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)) : nil
        return [episode.published?.formatted(date: .long, time: .omitted), length].compactMap(\.self).joined(separator: " · ")
    }
}

/// UIKit's text view, because SwiftUI's text can't draw a thick underline. Its text can also be selected and copied.
private struct NotesText: UIViewRepresentable {
    let notes: ShowNotes?
    let title: String?
    let details: String
    let colour: ShowColour
    let topInset: Double
    let isShowing: Bool
    let jump: (Double) -> Void

    /// What the text was made from, so it's only laid out again when that changes and never loses its place.
    struct Content: Equatable {
        var notes: ShowNotes?
        var title: String?
        var details: String
        var colour: ShowColour
        var size: DynamicTypeSize
    }

    @MainActor final class Coordinator: NSObject, UITextViewDelegate {
        let view = UITextView()
        var content: Content?
        var jump: (Double) -> Void = { _ in }

        func textView(_ textView: UITextView, primaryActionFor item: UITextItem, defaultAction: UIAction) -> UIAction? {
            guard case .link(let url) = item.content, let time = NotesText.time(url) else { return defaultAction }
            return UIAction { [weak self] _ in self?.jump(time) }
        }

        func textView(_ textView: UITextView, menuConfigurationFor item: UITextItem, defaultMenu: UIMenu) -> UITextItem.MenuConfiguration? {
            // There's no page to preview for a time.
            if case .link(let url) = item.content, NotesText.time(url) != nil { return nil }
            return .init(menu: defaultMenu)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// The text view sits inside a plain one, so it can be taken out while it's turned away.
    func makeUIView(context: Context) -> UIView {
        let view = context.coordinator.view
        view.isEditable = false
        view.backgroundColor = .clear
        view.contentInsetAdjustmentBehavior = .never
        view.textContainerInset = UIEdgeInsets(top: topInset, left: 28, bottom: 100, right: 28)
        view.textContainer.lineFragmentPadding = 0
        view.alwaysBounceVertical = true
        if #available(iOS 26, *) {
            // The system's blur at the edges covers too much here, and the notes have their own fade.
            view.topEdgeEffect.isHidden = true
            view.bottomEdgeEffect.isHidden = true
        }
        view.delegate = context.coordinator
        view.accessibilityIdentifier = "Show notes text"
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        return UIView()
    }

    func updateUIView(_ holder: UIView, context: Context) {
        let view = context.coordinator.view
        context.coordinator.jump = jump
        // VoiceOver can still find it if it's only hidden. It keeps its place in the text.
        if !isShowing {
            view.removeFromSuperview()
        } else if view.superview == nil {
            view.frame = holder.bounds
            holder.addSubview(view)
        }
        let content = Content(notes: notes, title: title, details: details, colour: colour, size: context.environment.dynamicTypeSize)
        guard context.coordinator.content != content else { return }
        context.coordinator.content = content
        let ink = UIColor(Color(colour.ink))
        view.linkTextAttributes = [.foregroundColor: ink]
        view.tintColor = ink
        view.indicatorStyle = colour.ink == .lightInk ? .white : .black
        view.attributedText = text(ink)
    }

    // MARK: Type

    private func font(_ size: Double, _ weight: UIFont.Weight, _ style: UIFont.TextStyle = .body) -> UIFont {
        UIFontMetrics(forTextStyle: style).scaledFont(for: .systemFont(ofSize: size, weight: weight))
    }

    private func text(_ ink: UIColor) -> NSAttributedString {
        let text = NSMutableAttributedString()
        func add(_ string: String, _ font: UIFont, _ paragraph: NSParagraphStyle, _ more: [NSAttributedString.Key: Any] = [:]) {
            text.append(NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: ink, .paragraphStyle: paragraph].merging(more) { $1 }))
        }
        func style(above: Double, indent: Double = 0, tight: Bool = false) -> NSMutableParagraphStyle {
            let style = NSMutableParagraphStyle()
            style.paragraphSpacingBefore = above
            style.lineHeightMultiple = tight ? 0.92 : 1.08
            style.headIndent = indent
            style.tabStops = [NSTextTab(textAlignment: .left, location: indent)]
            style.defaultTabInterval = 24
            return style
        }

        let regular = font(18, .medium), strong = font(18, .black)
        if let title { add("\(title)\n", font(34, .black, .largeTitle), style(above: 0, tight: true)) }
        add(details, font(15, .bold, .subheadline), style(above: title == nil ? 0 : 6))
        guard let notes else { return text }
        if notes.lines.isEmpty { add("\nThis episode has no show notes.", regular, style(above: 14)) }

        for line in notes.lines {
            var (body, bold, paragraph) = (regular, strong, style(above: line.startsParagraph ? 14 : 3))
            var marker = ""
            switch line.kind {
            case .text: break
            case .heading:
                body = font(24, .black, .title2)
                bold = body
                paragraph = style(above: 22, tight: true)
            case .item(let level, let mark):
                // Room for two figures.
                let width = mark?.hasSuffix(".") == true ? 34.0 : 24
                let indent = 24.0 * Double(level - 1) + width
                paragraph = style(above: line.startsParagraph ? 14 : 6, indent: indent)
                paragraph.firstLineHeadIndent = mark == nil ? indent : indent - width
                marker = mark.map { "\($0)\t" } ?? ""
            }
            add("\n\(marker)", marker.isEmpty ? body : strong, paragraph)
            for span in line.spans {
                let link = span.target.map { target in
                    // The thickest line UIKit has, in keeping with the heavy type.
                    [.link: Self.url(target), .underlineStyle: NSUnderlineStyle.thick.rawValue, .underlineColor: ink] as [NSAttributedString.Key: Any]
                }
                add(span.text, span.isBold || link != nil ? bold : body, paragraph, link ?? [:])
            }
        }
        return text
    }

    // MARK: Times as links

    private static let scheme = "arss-time"

    private static func url(_ target: ShowNotes.Target) -> URL {
        switch target {
        case .web(let url): url
        case .time(let seconds): URL(string: "\(scheme):\(Int(seconds))")!
        }
    }

    /// Links in notes can only be web ones, so a feed can't make one of these itself.
    fileprivate static func time(_ url: URL) -> Double? {
        url.scheme == scheme ? Double(url.absoluteString.dropFirst(scheme.count + 1)) : nil
    }
}

/// Something with a front and a back that turns over sideways.
struct TwoSided<Front: View, Back: View>: View, Animatable {
    /// In degrees. The front shows at 0 and the back at 180, and it can keep going either way.
    var turn: Double
    /// Changes over without the movement.
    let fades: Bool
    /// Each is told whether it's showing. Hiding it here isn't enough to keep VoiceOver away from what's inside.
    @ViewBuilder let front: (Bool) -> Front
    @ViewBuilder let back: (Bool) -> Back

    nonisolated var animatableData: Double {
        get { turn }
        set { turn = newValue }
    }

    var body: some View {
        let isFront = cos(turn * .pi / 180) > 0
        // Each side is turned on its own, so that whichever is showing is flat when it comes to rest.
        ZStack {
            side(front(isFront), isShowing: isFront, turn)
            side(back(!isFront), isShowing: !isFront, turn - 180)
        }
    }

    private func side(_ view: some View, isShowing: Bool, _ degrees: Double) -> some View {
        view
            .rotation3DEffect(.degrees(fades ? 0 : degrees.remainder(dividingBy: 360)), axis: (x: 0, y: 1, z: 0), perspective: 0.4)
            .opacity(isShowing ? 1 : 0)
            .allowsHitTesting(isShowing)
    }
}
