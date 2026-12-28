import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255,
                  blue: Double(hex & 255) / 255)
    }
}

/// A block landscape before sunrise, drawn in code. `light` runs from 0 (night) to 1 (sun up).
struct Dawn: View, Animatable {
    var light: Double

    var animatableData: Double {
        get { light }
        set { light = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let block = max(6, (size.height / 44).rounded())
            let horizon = (size.height * 0.66 / block).rounded() * block
            sky(context, size, horizon)
            stars(context, size, horizon, block)
            sun(context, size, horizon, block)
            ridge(context, size, base: horizon, block: block, height: 7, seed: 1.3,
                  color: mix(0x16273F, 0x7A5564))
            ridge(context, size, base: horizon, block: block, height: 4, seed: 4.1,
                  color: mix(0x101E33, 0x4A3B52))
            water(context, size, horizon, block)
            shore(context, size, block)
        }
        .accessibilityHidden(true)
    }

    private func mix(_ night: UInt32, _ day: UInt32) -> Color {
        let t = min(max(light, 0), 1)
        func channel(_ shift: UInt32) -> Double {
            let a = Double(night >> shift & 255), b = Double(day >> shift & 255)
            return (a + (b - a) * t) / 255
        }
        return Color(.sRGB, red: channel(16), green: channel(8), blue: channel(0))
    }

    /// The same value for the same input every time, from 0 to 1.
    private func noise(_ value: Double) -> Double {
        let x = sin(value * 127.1 + 11.7) * 43758.5453
        return x - x.rounded(.down)
    }

    private func sunCenter(_ size: CGSize, _ horizon: CGFloat, _ block: CGFloat) -> CGPoint {
        CGPoint(x: size.width * 0.72, y: horizon + block * 5 - light * (horizon * 0.56 + block * 5))
    }

    private func sky(_ context: GraphicsContext, _ size: CGSize, _ horizon: CGFloat) {
        let colors = Gradient(stops: [
            .init(color: mix(0x070D1A, 0x16304F), location: 0),
            .init(color: mix(0x0E1B31, 0x4C5A7D), location: 0.5),
            .init(color: mix(0x24344F, 0xE08A62), location: 0.88),
            .init(color: mix(0x4A4658, 0xFFC27D), location: 1),
        ])
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
            colors, startPoint: .zero, endPoint: CGPoint(x: 0, y: horizon)))
    }

    private func stars(_ context: GraphicsContext, _ size: CGSize, _ horizon: CGFloat, _ block: CGFloat) {
        for index in 0..<70 {
            let n = Double(index)
            let side = noise(n + 300) > 0.8 ? block * 0.36 : block * 0.2
            let y = noise(n + 100) * horizon * 0.72
            let star = CGRect(x: noise(n) * size.width, y: y, width: side, height: side)
            let strength = (0.25 + noise(n + 200) * 0.6) * max(0, 1 - light * 1.15)
            context.fill(Path(star), with: .color(.white.opacity(strength)))
        }
    }

    private func sun(_ context: GraphicsContext, _ size: CGSize, _ horizon: CGFloat, _ block: CGFloat) {
        let center = sunCenter(size, horizon, block)
        let reach = size.height * 0.85
        context.fill(
            Path(CGRect(x: 0, y: 0, width: size.width, height: horizon)),
            with: .radialGradient(
                Gradient(colors: [Color(hex: 0xFFB46B).opacity(0.22 + light * 0.4), .clear]),
                center: center, startRadius: 0, endRadius: reach))
        var above = context
        above.clip(to: Path(CGRect(x: 0, y: 0, width: size.width, height: horizon)))
        for (side, color) in [(12.0, Color(hex: 0xFFC98A).opacity(0.35)), (9, Color(hex: 0xFFE7BD))] {
            let length = block * side
            above.fill(Path(CGRect(x: center.x - length / 2, y: center.y - length / 2,
                                   width: length, height: length)), with: .color(color))
        }
    }

    private func ridge(_ context: GraphicsContext, _ size: CGSize, base: CGFloat, block: CGFloat,
                       height: Double, seed: Double, color: Color) {
        var path = Path()
        for column in 0...Int(size.width / block) {
            let x = Double(column)
            let wave = sin(x * 0.075 + seed) * 0.55 + sin(x * 0.19 + seed * 3) * 0.3
                + (noise((x / 2).rounded(.down) + seed * 50) - 0.5) * 0.35
            let top = max(1, ((wave + 0.75) * height).rounded()) * block
            path.addRect(CGRect(x: x * block, y: base - top, width: block, height: top))
        }
        context.fill(path, with: .color(color))
    }

    private func water(_ context: GraphicsContext, _ size: CGSize, _ horizon: CGFloat, _ block: CGFloat) {
        let area = CGRect(x: 0, y: horizon, width: size.width, height: size.height - horizon)
        context.fill(Path(area), with: .linearGradient(
            Gradient(colors: [mix(0x1B2B45, 0xA86A62), mix(0x0A1322, 0x23314D)]),
            startPoint: area.origin, endPoint: CGPoint(x: 0, y: size.height)))
        let center = sunCenter(size, horizon, block).x
        for row in 0..<Int(area.height / block) {
            let n = Double(row)
            for dash in 0..<3 {
                let key = n * 7 + Double(dash)
                let width = ((2 + noise(key) * 6) * block).rounded()
                let x = center + (noise(key + 40) - 0.5) * block * (8 + n * 1.3) - width / 2
                let glint = CGRect(x: x, y: horizon + (n + 0.35) * block, width: width, height: block * 0.3)
                let fade = 1 - n / Double(area.height / block)
                context.fill(Path(glint), with: .color(
                    Color(hex: 0xFFD9A0).opacity((0.08 + light * 0.5) * fade)))
            }
        }
    }

    /// The near bank, with a few block trees.
    private func shore(_ context: GraphicsContext, _ size: CGSize, _ block: CGFloat) {
        let color = mix(0x050A13, 0x0D1524)
        let unit = (block * 1.5).rounded()
        let columns = Int(size.width / unit)
        var path = Path()
        for column in 0...columns {
            let x = Double(column), across = x / Double(max(columns, 1))
            let top = (1 + pow(across, 2) * 3 + noise((x / 3).rounded(.down) + 9) * 1.4).rounded() * unit
            path.addRect(CGRect(x: x * unit, y: size.height - top, width: unit, height: top))
        }
        for (across, trunk) in [(0.56, 3.0), (0.81, 5), (0.95, 3)] {
            let x = (Double(columns) * across).rounded() * unit
            let ground = size.height - unit * 2
            let crown = ground - trunk * unit
            path.addRect(CGRect(x: x, y: crown, width: unit, height: trunk * unit + unit))
            path.addRect(CGRect(x: x - unit * 2, y: crown - unit, width: unit * 5, height: unit * 2))
            path.addRect(CGRect(x: x - unit, y: crown - unit * 3, width: unit * 3, height: unit * 2))
        }
        context.fill(path, with: .color(color))
    }
}
