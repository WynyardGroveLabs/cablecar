import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255,
                  blue: Double(hex & 255) / 255)
    }
}

struct Palette {
    var skyTop, skyBottom, farHill, nearHill, ink, softInk, car, window, go, good: Color

    static func current(_ scheme: ColorScheme) -> Palette { scheme == .dark ? night : day }

    static let day = Palette(
        skyTop: Color(hex: 0xBFE0E6), skyBottom: Color(hex: 0xE6F3F0), farHill: Color(hex: 0x9CC9C2),
        nearHill: Color(hex: 0x2B6E64), ink: Color(hex: 0x0F3036), softInk: Color(hex: 0x2A5057),
        car: Color(hex: 0xE0472D), window: Color(hex: 0xFFE9B8), go: Color(hex: 0x1F6F63),
        good: Color(hex: 0x1F6F63))
    static let night = Palette(
        skyTop: Color(hex: 0x0D2029), skyBottom: Color(hex: 0x23474E), farHill: Color(hex: 0x1B4C4E),
        nearHill: Color(hex: 0x0C3231), ink: Color(hex: 0xF0F4EE), softInk: Color(hex: 0xB9D0CD),
        car: Color(hex: 0xF2684A), window: Color(hex: 0xFFDF94), go: Color(hex: 0x257D6F),
        good: Color(hex: 0x74D0BD))
}

/// The cable, from the phone (0) to the Mac (1), in the scene's 360 x 164 space.
enum Cable {
    static let size = CGSize(width: 360, height: 164)
    static let phone = CGPoint(x: 42, y: 92), mac = CGPoint(x: 314, y: 70), sag = CGPoint(x: 185, y: 106)

    static func point(_ t: Double) -> CGPoint {
        let u = 1 - t
        return CGPoint(x: u * u * phone.x + 2 * u * t * sag.x + t * t * mac.x,
                       y: u * u * phone.y + 2 * u * t * sag.y + t * t * mac.y)
    }
}

struct Hill: Shape {
    var left, dip, right: Double  // heights at the left edge, the middle and the right edge

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: left))
        path.addCurve(to: CGPoint(x: rect.maxX, y: right),
                      control1: CGPoint(x: rect.width * 0.32, y: dip), control2: CGPoint(x: rect.width * 0.62, y: dip))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: 0, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// The car, drawn hanging from the point (22, 0).
struct Car: View {
    var palette: Palette

    var body: some View {
        VStack(spacing: 0) {
            Capsule().fill(palette.ink).frame(width: 14, height: 4)
            Rectangle().fill(palette.ink).frame(width: 2, height: 9)
            ZStack {
                UnevenRoundedRectangle(topLeadingRadius: 5, bottomLeadingRadius: 8, bottomTrailingRadius: 8, topTrailingRadius: 5)
                    .fill(palette.car)
                HStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 1.5).fill(palette.window).frame(width: 9, height: 9)
                    }
                }
                .offset(y: -3)
            }
            .frame(width: 44, height: 25)
        }
        .frame(width: 44)
    }
}

/// Keeps the car on the curve while its position animates.
struct Ride: ViewModifier, Animatable {
    var t: Double
    var animatableData: Double {
        get { t }
        set { t = newValue }
    }

    func body(content: Content) -> some View {
        let point = Cable.point(t)
        content.offset(x: point.x - 22, y: point.y - 2)
    }
}

struct CableScene: View {
    /// 0 is at the phone, 1 is at the Mac.
    var position: Double
    var moving: Bool
    var title: String
    var detail: String

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let palette = Palette.current(scheme)
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [palette.skyTop, palette.skyBottom], startPoint: .top, endPoint: .bottom)
            Hill(left: 104, dip: 150, right: 84).fill(palette.farHill)
            Path { path in
                path.move(to: Cable.phone)
                path.addQuadCurve(to: Cable.mac, control: Cable.sag)
            }
            .stroke(palette.ink, lineWidth: 1.5)
            Hill(left: 134, dip: 168, right: 100).fill(palette.nearHill)
            Image(systemName: "iphone").font(.system(size: 42)).foregroundStyle(palette.ink)
                .position(x: Cable.phone.x - 14, y: 114)
            Image(systemName: "laptopcomputer").font(.system(size: 36)).foregroundStyle(palette.ink)
                .position(x: Cable.mac.x + 12, y: 84)
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !moving || reduceMotion)) { time in
                let sway = moving && !reduceMotion ? sin(time.date.timeIntervalSinceReferenceDate * 2.4) * 3 : 0
                Car(palette: palette).rotationEffect(.degrees(sway), anchor: .top)
            }
            .modifier(Ride(t: 0.13 + 0.7 * min(max(position, 0), 1)))
            .animation(reduceMotion ? nil : .smooth(duration: 0.9), value: position)

            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 19, weight: .bold, design: .rounded)).foregroundStyle(palette.ink)
                    .lineLimit(1).minimumScaleFactor(0.75)
                Text(detail).font(.system(size: 12, weight: .medium)).foregroundStyle(palette.softInk)
                    .monospacedDigit().lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 328, alignment: .leading)
            .padding(.init(top: 14, leading: 16, bottom: 0, trailing: 16))
        }
        .frame(width: Cable.size.width, height: Cable.size.height)
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(detail)
    }
}

/// The app icon. `Cablecar --icon out.png` draws it; see make-icon.sh.
struct IconArt: View {
    var body: some View {
        let palette = Palette.day
        ZStack {
            LinearGradient(colors: [palette.skyTop, palette.skyBottom], startPoint: .top, endPoint: .bottom)
            Hill(left: 560, dip: 760, right: 470).fill(palette.farHill)
            Hill(left: 700, dip: 850, right: 640).fill(palette.nearHill)
            Path { path in
                path.move(to: CGPoint(x: -20, y: 300))
                path.addLine(to: CGPoint(x: 844, y: 170))
            }
            .stroke(palette.ink, lineWidth: 16)
            Car(palette: palette).scaleEffect(11.5, anchor: .top).offset(y: -186)
                .frame(width: 824, height: 824, alignment: .top).offset(y: 402)
        }
        .frame(width: 824, height: 824)
        .clipShape(RoundedRectangle(cornerRadius: 185, style: .continuous))
        .padding(100)
    }
}
