import SwiftUI

/// 铺满整窗的底图，移植自「艾宾浩斯」
enum CanvasArt: String, CaseIterable, Identifiable {
    case mint, mist, dusk, dawn, moon, none
    var id: String { rawValue }

    var title: String {
        switch self {
        case .mint: "薄荷"
        case .mist: "雾蓝"
        case .dusk: "晚霞"
        case .dawn: "晨光"
        case .moon: "月白"
        case .none: "纯净"
        }
    }

    static func named(_ raw: String) -> CanvasArt { CanvasArt(rawValue: raw) ?? .mint }
}

private func hex(_ v: UInt32) -> Color { Color(nsColor: NSColor(hex: v)) }

struct CanvasArtView: View {
    var art: CanvasArt
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            Group {
                if scheme == .dark { DarkArt(art: art) } else { LightArt(art: art) }
            }
            .id("\(art.rawValue)-\(scheme == .dark)")
            .transition(.opacity)
        }
        .animation(Motion.resolve(Motion.canvasFade), value: art)
        .animation(Motion.resolve(Motion.canvasFade), value: scheme)
        .clipped()
        .accessibilityHidden(true)
    }
}

private struct LightArt: View {
    let art: CanvasArt

    var body: some View {
        GeometryReader { g in
            switch art {
            case .mint: Band(size: g.size, base: hex(0xE5ECE5), core: hex(0xC1D9C9), band: hex(0xCDE0D3), halo: hex(0xD6E5DA))
            case .mist: Band(size: g.size, base: hex(0xE5E9EE), core: hex(0xC2D1E0), band: hex(0xCEDBE7), halo: hex(0xD7E1EA))
            case .dusk:
                ZStack {
                    LinearGradient(stops: [.init(color: hex(0xD2DCEA), location: 0), .init(color: hex(0xE1E4EC), location: 0.40),
                                           .init(color: hex(0xECE7EA), location: 0.70), .init(color: hex(0xECDBD8), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                    Glow(size: g.size, color: hex(0xE8C8C3), center: CGPoint(x: 0.5, y: 1), radii: CGSize(width: 0.80, height: 0.50))
                }
            case .dawn:
                ZStack {
                    LinearGradient(stops: [.init(color: hex(0xEFE8D8), location: 0), .init(color: hex(0xEBEBE0), location: 0.42),
                                           .init(color: hex(0xDDE8DC), location: 0.72), .init(color: hex(0xC9DDCC), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                    Glow(size: g.size, color: hex(0xF1E3C9), center: CGPoint(x: 0.5, y: 0), radii: CGSize(width: 0.70, height: 0.45))
                }
            case .moon:
                LinearGradient(stops: [.init(color: hex(0xC8D2DE), location: 0), .init(color: hex(0xD8DFE8), location: 0.28),
                                       .init(color: hex(0xE6EAEF), location: 0.58), .init(color: hex(0xF1F2F2), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            case .none: hex(0xF4F2EC)
            }
        }
    }
}

/// 深色下六张共用同一条夜色渐变（和网页版一样），再各自透出一点原来的颜色，选哪张看得出来
private struct DarkArt: View {
    let art: CanvasArt

    var body: some View {
        GeometryReader { g in
            ZStack {
                switch art {
                case .mint, .mist: night.frame(width: g.size.width * 2.2, height: g.size.height * 2.2).rotationEffect(.degrees(-24))
                default: night
                }
                tint(g.size)
            }
            .frame(width: g.size.width, height: g.size.height)
        }
    }

    private var night: LinearGradient {
        LinearGradient(stops: [.init(color: hex(0x1B2436), location: 0), .init(color: hex(0x141B27), location: 0.6), .init(color: hex(0x101520), location: 1)],
                       startPoint: .top, endPoint: .bottom)
    }

    @ViewBuilder private func tint(_ size: CGSize) -> some View {
        switch art {
        case .mint: Band(size: size, base: .clear, core: hex(0x5FA88A).opacity(0.20), band: hex(0x5FA88A).opacity(0.14), halo: hex(0x5FA88A).opacity(0.09))
        case .mist: Band(size: size, base: .clear, core: hex(0x6E9BD0).opacity(0.22), band: hex(0x6E9BD0).opacity(0.15), halo: hex(0x6E9BD0).opacity(0.09))
        case .dusk: Glow(size: size, color: hex(0xC97A74).opacity(0.26), center: CGPoint(x: 0.5, y: 1), radii: CGSize(width: 0.95, height: 0.60))
        case .dawn: Glow(size: size, color: hex(0xC9A566).opacity(0.20), center: CGPoint(x: 0.5, y: 0), radii: CGSize(width: 0.90, height: 0.55))
        case .moon: LinearGradient(colors: [hex(0x9DB2CC).opacity(0.20), .clear], startPoint: .top, endPoint: .init(x: 0.5, y: 0.75))
        case .none: Color.clear
        }
    }
}

/// 一条斜着的同色带：网页版是把 2.2 倍大的画布转 -24°，中间放两层椭圆
private struct Band: View {
    let size: CGSize
    let base, core, band, halo: Color

    var body: some View {
        ZStack {
            base
            ZStack {
                ellipse([.init(color: halo, location: 0), .init(color: halo.opacity(0), location: 1)], rx: 0.42, ry: 0.27)
                ellipse([.init(color: core, location: 0), .init(color: band, location: 0.42), .init(color: band.opacity(0), location: 1)], rx: 0.27, ry: 0.145)
            }
            .rotationEffect(.degrees(-24))
        }
        .frame(width: size.width, height: size.height)
    }

    private func ellipse(_ stops: [Gradient.Stop], rx: CGFloat, ry: CGFloat) -> some View {
        EllipticalGradient(stops: stops, center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
            .frame(width: size.width * 2.2 * rx * 2, height: size.height * 2.2 * ry * 2)
            .fixedSize()
    }
}

/// 从某个点散开的一团光。`center`、`radii` 都是相对整块大小的比例
private struct Glow: View {
    let size: CGSize
    let color: Color
    let center: CGPoint
    let radii: CGSize

    var body: some View {
        EllipticalGradient(colors: [color, color.opacity(0)], center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
            .frame(width: size.width * radii.width * 2, height: size.height * radii.height * 2)
            .position(x: size.width * center.x, y: size.height * center.y)
    }
}
