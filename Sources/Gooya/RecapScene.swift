import SwiftUI

/// The logo's two quote marks with eyes, a mouth, and a cursor beside them. Sizes are in units: a mark is 5 wide.
struct Face {
    enum Mood { case asleep, awake, king }
    static let size = CGSize(width: 14.2, height: 13.8)

    var mood: Mood
    /// How far the mouth is open, from 0 to 1. Nil smiles.
    var mouth: Double?
    var blink = false
    var look = CGPoint.zero
    var showsCursor = true

    init(words: Int, mouth: Double? = nil) {
        mood = words == 0 ? .asleep : words < 5000 ? .awake : .king
        self.mouth = mouth
    }

    /// Draws the face standing on `foot`.
    func draw(in context: GraphicsContext, foot: CGPoint, unit: Double, angle: Angle = .zero) {
        var c = context
        c.translateBy(x: foot.x, y: foot.y)
        c.rotate(by: angle)
        c.scaleBy(x: unit, y: unit)
        c.translateBy(x: -Self.size.width / 2, y: -Self.size.height)
        for x in [0, 6.2] {
            var eye = c
            eye.translateBy(x: x, y: 0)
            eye.fill(Self.mark, with: .color(.gooyaRed))
            if mood == .asleep || blink {
                eye.stroke(Path { $0.move(to: CGPoint(x: 1.2, y: 6.6)); $0.addQuadCurve(to: CGPoint(x: 3.8, y: 6.6), control: CGPoint(x: 2.5, y: 7.9)) },
                           with: .color(.white), style: StrokeStyle(lineWidth: 0.45, lineCap: .round))
            } else {
                eye.fill(Self.circle(2.5, 6.75, 1.65), with: .color(.white))
                eye.fill(Self.circle(2.5 + look.x * 0.7, 6.75 + look.y * 0.7, 0.85), with: .color(.black))
                eye.fill(Self.circle(2.8 + look.x * 0.7, 6.4 + look.y * 0.7, 0.25), with: .color(.white))
            }
        }
        if let mouth {
            let height = 0.5 + 2.8 * mouth, width = 3.6 - mouth
            let lips = Path(ellipseIn: CGRect(x: 5.6 - width / 2, y: 11.9 - height / 2, width: width, height: height))
            c.fill(lips, with: .color(.gooyaRed))
            var inside = c
            inside.clip(to: lips)
            inside.fill(Self.circle(5.6, 12.3 + height / 2, 1.3), with: .color(Color(red: 1, green: 0.66, blue: 0.68)))
        } else if mood == .asleep {
            c.fill(Self.circle(5.6, 11.6, 0.55), with: .color(.gooyaRed))
        } else {
            c.fill(Path {
                $0.move(to: CGPoint(x: 3.6, y: 10.9))
                $0.addLine(to: CGPoint(x: 7.6, y: 10.9))
                $0.addCurve(to: CGPoint(x: 3.6, y: 10.9), control1: CGPoint(x: 7.6, y: 14.2), control2: CGPoint(x: 3.6, y: 14.2))
            }, with: .color(.gooyaRed))
        }
        if showsCursor {
            c.fill(Path(roundedRect: CGRect(x: 12.9, y: 0.4, width: 1.3, height: 9.2), cornerRadius: 0.65), with: .color(.white))
        }
        if mood == .king {
            c.fill(Path {
                $0.addLines([(2.6, -0.4), (2.1, -4), (4.1, -2.4), (5.6, -4.8), (7.1, -2.4), (9.1, -4), (8.6, -0.4)].map { CGPoint(x: $0.0, y: $0.1) })
                $0.closeSubpath()
            }, with: .color(Color(red: 1, green: 0.78, blue: 0.3)))
        }
    }

    private static func circle(_ x: Double, _ y: Double, _ r: Double) -> Path {
        Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
    }

    /// One quote mark of the logo.
    private static let mark = Path {
        $0.move(to: CGPoint(x: 0, y: 6.6))
        $0.addCurve(to: CGPoint(x: 4, y: 0), control1: CGPoint(x: 0, y: 3.6), control2: CGPoint(x: 1.4, y: 1.2))
        $0.addLine(to: CGPoint(x: 4.7, y: 1.5))
        $0.addCurve(to: CGPoint(x: 2.4, y: 4.1), control1: CGPoint(x: 3.5, y: 2.1), control2: CGPoint(x: 2.7, y: 3))
        $0.addCurve(to: CGPoint(x: 5, y: 6.7), control1: CGPoint(x: 3.8, y: 4), control2: CGPoint(x: 5, y: 5.2))
        $0.addCurve(to: CGPoint(x: 2.5, y: 9.4), control1: CGPoint(x: 5, y: 8.2), control2: CGPoint(x: 3.9, y: 9.4))
        $0.addCurve(to: CGPoint(x: 0, y: 6.6), control1: CGPoint(x: 1, y: 9.4), control2: CGPoint(x: 0, y: 8.2))
    }
}

/// The recap at one moment: the face talks, and its words pile up under it. It depends on nothing but `recap`
/// and `time`, so the window, the picture and the video all show the same thing.
struct RecapScene: View {
    nonisolated static let side = 540.0
    nonisolated static let duration = 10.0
    private static let ground = 398.0
    private static let talking = 0.7...4.2

    let recap: Recap
    let time: Double

    var body: some View {
        ZStack(alignment: .top) {
            Color(red: 0x1C / 255, green: 0x1C / 255, blue: 0x1E / 255)
            Canvas { context, _ in draw(context) }
            VStack(spacing: 0) {
                Text(recap.title).font(.system(size: 18, weight: .medium)).foregroundStyle(.gray)
                Text(count.formatted(.number.locale(Locale(identifier: "en_US"))))
                    .font(.system(size: 92, weight: .heavy, design: .rounded)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .frame(height: 96)
                Text(recap.caption).font(.system(size: 20, weight: .semibold)).foregroundStyle(Color.gooyaRed)
            }
            .padding(.top, 26)
            .padding(.horizontal, 30)
            Text(recap.joke)
                .font(.system(size: 21, weight: .bold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(width: 460, height: 54)
                .scaleEffect(pop(4.4, 4.9))
                .offset(y: 410)
            HStack(spacing: 28) {
                ForEach(Array(recap.facts.enumerated()), id: \.offset) { index, fact in
                    let shown = ramp(4.9 + Double(index) * 0.2, 5.3 + Double(index) * 0.2)
                    HStack(spacing: 5) {
                        Text(fact.value).fontWeight(.bold)
                        Text(fact.label).foregroundStyle(.gray)
                    }
                    .opacity(shown)
                    .offset(y: 12 * (1 - shown))
                }
            }
            .font(.system(size: 15))
            .fixedSize()
            .offset(y: 474)
            Text("Gooya · pmzi.dev/gooya").font(.system(size: 12)).foregroundStyle(.gray).offset(y: 508)
        }
        .foregroundStyle(.white)
        .frame(width: Self.side, height: Self.side)
        .clipped()
        .environment(\.colorScheme, .dark)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(recap.title): \(recap.stats.words) \(recap.caption). \(recap.joke)")
    }

    // MARK: Timing

    private func ramp(_ from: Double, _ to: Double) -> Double {
        let x = min(max((time - from) / (to - from), 0), 1)
        return x * x * (3 - 2 * x)
    }

    /// Grows from nothing, a little too far, and back to 1.
    private func pop(_ from: Double, _ to: Double) -> Double {
        let x = min(max((time - from) / (to - from), 0), 1) - 1
        return max(0.001, 1 + 2.7 * x * x * x + 1.7 * x * x)
    }

    private var isTalking: Bool { recap.stats.words > 0 && Self.talking.contains(time) }

    private var count: Int { Int((Double(recap.stats.words) * ramp(Self.talking.lowerBound, Self.talking.upperBound)).rounded()) }

    // MARK: Drawing

    private struct Block {
        let center: CGPoint
        let width: Double
        let row: Int
    }

    private static let rowHeight = 14.0

    /// Where each word ends up. Few words get a block each; after that the pile grows ever slower.
    private var pile: [Block] {
        let words = recap.stats.words
        let count = words <= 12 ? words : min(Int(12 + 16 * log10(Double(words) / 12)), 52)
        var blocks: [Block] = [], row: [Double] = [], index = 0
        func finishRow() {
            let level = (blocks.last?.row ?? -1) + 1
            var x = Self.side / 2 - (row.reduce(0, +) + 5 * Double(row.count - 1)) / 2
            let y = Self.ground - Self.rowHeight * (Double(level) + 0.5)
            for width in row {
                blocks.append(Block(center: CGPoint(x: x + width / 2, y: y), width: width, row: level))
                x += width + 5
            }
            row = []
        }
        while index < count {
            let width = 16 + 30 * noise(index, 1)
            let room = 440 - 40 * Double((blocks.last?.row ?? -1) + 1)
            if !row.isEmpty, row.reduce(width, +) + 5 * Double(row.count) > room { finishRow() }
            row.append(width)
            index += 1
        }
        if !row.isEmpty { finishRow() }
        return blocks
    }

    /// The same "random" number from 0 to 1 every time.
    private func noise(_ index: Int, _ salt: Int) -> Double {
        let x = sin(Double(index) * 12.9898 + Double(salt) * 78.233) * 43758.5453
        return x - floor(x)
    }

    private func draw(_ context: GraphicsContext) {
        let words = recap.stats.words, pile = pile
        let flight = 0.75
        let step = pile.isEmpty ? 0 : (Self.talking.upperBound - Self.talking.lowerBound - flight) / Double(pile.count)
        func landing(_ index: Int) -> Double { Self.talking.lowerBound + step * Double(index) + flight }

        // The face rides up as each row of the pile fills.
        var height = 0.0
        for row in Set(pile.map(\.row)) {
            let first = pile.firstIndex { $0.row == row }!
            height += Self.rowHeight * ramp(landing(first) - 0.15, landing(first) + 0.1)
        }
        let grown = min(log10(Double(words) + 1) / 4, 1)
        let swell = 1 + 0.12 * sin(ramp(4.1, 4.7) * .pi)
        let unit = (6 + (words < 5000 ? 3 : 1) * grown * ramp(0.7, 4.2)) * pop(0, 0.6) * swell
        // After talking it sways and looks around, and is back at rest in the last frame.
        let idle = words > 0 ? ramp(4.7, 5.3) * (1 - ramp(9.3, 9.9)) : 0
        let bounce = isTalking ? 5 * abs(sin(time * 9)) : 5 * idle * abs(sin(time * 3))
        let foot = CGPoint(x: Self.side / 2, y: Self.ground - height - 4 - bounce)

        var face = Face(words: words, mouth: isTalking ? abs(sin(time * 13)) * (0.6 + 0.4 * sin(time * 5)) : nil)
        face.blink = (0.45...0.55).contains(time) || (5.3...5.42).contains(time) || (7.4...7.52).contains(time) || (7.7...7.82).contains(time)
        face.look = isTalking ? CGPoint(x: sin(time * 3), y: 0.4 * cos(time * 4)) : CGPoint(x: idle * sin(time * 1.7), y: 0.3 * idle * cos(time * 2.3))
        // The cursor keeps blinking, and is there in the last frame.
        face.showsCursor = isTalking || Int((Self.duration - time) * 2) % 2 == 0
        face.draw(in: context, foot: foot, unit: unit, angle: .degrees(isTalking ? 5 * sin(time * 7) : 5 * idle * sin(time * 3)))

        if words == 0 {
            for index in 0..<3 {
                let rise = (time * 0.3 + Double(index) / 3).truncatingRemainder(dividingBy: 1)
                var z = context
                z.opacity = sin(rise * .pi)
                z.draw(Text("z").font(.system(size: 18 + 22 * rise, weight: .heavy, design: .rounded)).foregroundColor(.gray),
                       at: CGPoint(x: foot.x + 60 + 45 * rise + 6 * sin(rise * 9), y: foot.y - 80 - 70 * rise))
            }
        }

        let mouth = CGPoint(x: foot.x - 1.5 * unit, y: foot.y - 2 * unit)
        for (index, block) in pile.enumerated() {
            let x = (time - landing(index) + flight) / flight
            guard x > 0 else { continue }
            let p = min(x, 1), side = block.center.x < Self.side / 2 ? -1.0 : 1.0
            // Fly out to the side, so the words don't fall through the face.
            let arc = 4 * p * (1 - p)
            let center = CGPoint(x: mouth.x + (block.center.x - mouth.x) * p + side * 70 * arc,
                                 y: mouth.y + (block.center.y - mouth.y) * p - (60 + 50 * noise(index, 2)) * arc)
            var c = context
            c.translateBy(x: center.x, y: center.y)
            c.rotate(by: .degrees(360 * side * (1 - p)))
            c.scaleBy(x: 0.3 + 0.7 * p, y: 0.3 + 0.7 * p)
            let color: Color = noise(index, 3) < 0.3 ? .gooyaRed : .white.opacity(0.35 + 0.6 * noise(index, 4))
            c.fill(Path(roundedRect: CGRect(x: -block.width / 2, y: -4.5, width: block.width, height: 9), cornerRadius: 4.5), with: .color(color))
        }
    }
}
