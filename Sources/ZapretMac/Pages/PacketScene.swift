import SwiftUI

/// What ZapretMac does, as a small loop: a packet with a site's name leaves the
/// Mac, goes past the provider's filter in two pieces, is whole again at the
/// site, and the page opens. Runs only while its window can be seen.
struct PacketScene: View {
    /// Holds one moment of the loop, from 0 to 1, for snapshots.
    var frozen: Double?
    /// The picture for Reduce Motion, also without that setting.
    var isStill = false
    /// Draws like Increase Contrast, also without that setting.
    var isHighContrast = false

    @Environment(\.self) private var environment
    @State private var windowVisible = false
    @State private var start = Date.now

    static let size = CGSize(width: 480, height: 192)
    /// A moment that shows the idea: the pieces next to a filter that finds no name.
    static let sampleMoment = 0.4
    private static let loop: TimeInterval = 5.6

    var body: some View {
        Group {
            if isStill || environment.accessibilityReduceMotion {
                scene(.still)
            } else if let frozen {
                scene(Moment(frozen))
            } else {
                TimelineView(.animation(minimumInterval: 1 / 60, paused: !windowVisible)) { context in
                    let time = max(0, context.date.timeIntervalSince(start))
                    scene(Moment(time.truncatingRemainder(dividingBy: Self.loop) / Self.loop))
                }
                .onWindowVisibility { visible in
                    if visible, !windowVisible { start = .now }
                    windowVisible = visible
                }
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("A packet with the site's name leaves this Mac in two pieces, passes the filter unread, and is whole again at the site."))
        .accessibilityAddTraits(.isImage)
    }

    // MARK: - Time

    /// How far each part of the story is, from 0 to 1.
    private struct Moment {
        /// The packet's way from the Mac to the site.
        var travel = 0.0
        var split = 0.0
        /// The site has the packet.
        var arrived = 0.0
        /// The answer's way back to the Mac.
        var answer = 0.0
        /// The page is open on the Mac.
        var opened = 0.0

        /// The whole story in one picture.
        static let still = Moment(travel: 0.42, split: 1, arrived: 1, answer: 0, opened: 1)

        init(travel: Double, split: Double, arrived: Double, answer: Double, opened: Double) {
            self.travel = travel
            self.split = split
            self.arrived = arrived
            self.answer = answer
            self.opened = opened
        }

        init(_ time: Double) {
            let end = Self.ramp(time, 0.95, 1)
            travel = Self.ramp(time, 0.04, 0.68)
            split = Self.ramp(time, 0.2, 0.29) - Self.ramp(time, 0.45, 0.54)
            arrived = Self.ramp(time, 0.65, 0.7) - end
            answer = Self.ramp(time, 0.7, 0.8)
            opened = Self.ramp(time, 0.78, 0.84) - end
        }

        /// 0 before `start`, 1 after `end`, and a soft curve between.
        private static func ramp(_ time: Double, _ start: Double, _ end: Double) -> Double {
            let t = min(max((time - start) / (end - start), 0), 1)
            return t * t * (3 - 2 * t)
        }
    }

    // MARK: - Drawing

    private func scene(_ moment: Moment) -> some View {
        let middle = Self.size.height / 2
        let mac: CGFloat = 72, site = Self.size.width - 36
        let filterX = (mac + site) / 2
        // Starts and ends out of sight, behind the Mac and the site.
        let x = mac - 20 + (site - mac + 80) * moment.travel
        let split = moment.split
        return ZStack {
            Capsule().fill(line)
                .frame(width: site - mac, height: 2)
                .position(x: filterX, y: middle) // grid: ok a drawing
            // The answer runs back from the site.
            Capsule().fill(Palette.accent)
                .frame(width: 48, height: 4)
                .opacity(moment.answer > 0 && moment.answer < 1 ? 1 : 0)
                .position(x: site + (mac - site) * moment.answer, y: middle) // grid: ok a drawing
            filter(isBlind: split > 0.5)
                .position(x: filterX, y: middle) // grid: ok a drawing
            ZStack {
                piece("discord", isLeft: true)
                    .position(x: x - 24 - 8 * split, y: middle - 20 * split) // grid: ok a drawing
                piece(".com", isLeft: false)
                    .position(x: x + 36 + 8 * split, y: middle + 20 * split) // grid: ok a drawing
            }
            .mask {
                Rectangle()
                    .frame(width: site - mac)
                    .position(x: filterX, y: middle) // grid: ok a drawing
            }
            MacBook(opened: moment.opened, stroke: outline)
                .position(x: mac, y: middle) // grid: ok a drawing
            server(isLit: moment.arrived > 0.5)
                .scaleEffect(1 + 0.08 * moment.arrived)
                .position(x: site, y: middle) // grid: ok a drawing
        }
    }

    /// The provider's filter: an eye that finds no name in the pieces.
    private func filter(isBlind: Bool) -> some View {
        Capsule()
            .fill(Color(nsColor: .controlBackgroundColor))
            .overlay(Capsule().fill(.orange.opacity(isBlind ? 0 : 0.12)))
            .overlay(Capsule().strokeBorder(isBlind ? AnyShapeStyle(outline) : AnyShapeStyle(.orange), lineWidth: 1))
            .overlay(alignment: .top) {
                Image(systemName: isBlind ? "eye.slash.fill" : "eye.fill")
                    .font(.title3)
                    .foregroundStyle(isBlind ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                    .padding(.top, Space.lg)
            }
            .frame(width: 48, height: Self.size.height)
    }

    private func piece(_ text: String, isLeft: Bool) -> some View {
        // Rounded outside, sharp where it was cut.
        let outer: CGFloat = 8, cut: CGFloat = 0
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: isLeft ? outer : cut, bottomLeadingRadius: isLeft ? outer : cut,
            bottomTrailingRadius: isLeft ? cut : outer, topTrailingRadius: isLeft ? cut : outer)
        return Text(verbatim: text)
            .font(.callout.weight(.semibold).monospaced())
            .foregroundStyle(Palette.readableOnAccent(in: environment))
            .frame(width: isLeft ? 72 : 48, height: 28)
            .background(Palette.accent, in: shape)
    }

    private func server(isLit: Bool) -> some View {
        Image(systemName: isLit ? "checkmark" : "globe")
            .font(.title2.weight(.medium))
            .foregroundStyle(isLit ? AnyShapeStyle(Palette.readableOnAccent(in: environment)) : AnyShapeStyle(.secondary))
            .frame(width: 56, height: 56)
            .background(isLit ? AnyShapeStyle(Palette.accent) : AnyShapeStyle(Color(nsColor: .controlBackgroundColor)), in: Circle())
            .overlay(Circle().strokeBorder(outline, lineWidth: isLit ? 0 : 1))
    }

    private var strongLines: Bool { isHighContrast || environment.colorSchemeContrast == .increased }
    private var outline: Color { strongLines ? .primary : Color(nsColor: .tertiaryLabelColor) }
    private var line: Color { strongLines ? .secondary : Color(nsColor: .quaternaryLabelColor) }
}

/// A MacBook with a browser window: empty, then with the page.
private struct MacBook: View {
    let opened: Double
    let stroke: Color

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.xs) {
                    ForEach(0..<3, id: \.self) { _ in Circle().fill(stroke).frame(width: 4, height: 4) }
                    Capsule().fill(.quaternary).frame(height: 4)
                }
                ZStack {
                    page(AnyShapeStyle(.quaternary)).opacity(1 - opened)
                    page(AnyShapeStyle(Palette.accent)).opacity(opened)
                }
            }
            .padding(Space.sm)
            .frame(width: 112, height: 76)
            .background(Color(nsColor: .controlBackgroundColor), in: lid)
            .overlay(lid.strokeBorder(stroke, lineWidth: 2))
            UnevenRoundedRectangle(bottomLeadingRadius: 8, bottomTrailingRadius: 8)
                .fill(Color(nsColor: .controlBackgroundColor))
                .overlay(UnevenRoundedRectangle(bottomLeadingRadius: 8, bottomTrailingRadius: 8).strokeBorder(stroke, lineWidth: 2))
                .frame(width: 140, height: 8)
        }
    }

    private var lid: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: 8, topTrailingRadius: 8)
    }

    private func page(_ fill: AnyShapeStyle) -> some View {
        HStack(alignment: .top, spacing: Space.sm) {
            RoundedRectangle(cornerRadius: 4).fill(fill).frame(width: 36)
            VStack(alignment: .leading, spacing: Space.xs) {
                Capsule().fill(fill).frame(height: 4)
                Capsule().fill(fill).frame(height: 4)
                Capsule().fill(fill).frame(width: 28, height: 4)
            }
            .padding(.top, Space.xs)
        }
    }
}
