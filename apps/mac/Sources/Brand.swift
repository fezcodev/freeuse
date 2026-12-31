import AppKit
import SwiftUI

extension Color {
    init(light: NSColor, dark: NSColor) {
        self.init(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light })
    }
}

enum Brand {
    static let sky = Color(red: 0.12, green: 0.67, blue: 0.99)
    static let iris = Color(red: 0.55, green: 0.62, blue: 0.98)
    static let pink = Color(red: 0.94, green: 0.66, blue: 0.90)
    static let base = Color(light: NSColor(red: 0.985, green: 0.988, blue: 1, alpha: 1), dark: NSColor(red: 0.082, green: 0.090, blue: 0.118, alpha: 1))
    static let card = Color(light: NSColor(white: 1, alpha: 0.82), dark: NSColor(white: 1, alpha: 0.065))
    static let edge = Color(light: NSColor(white: 0, alpha: 0.06), dark: NSColor(white: 1, alpha: 0.10))
    static let good = Color(light: NSColor(red: 0.12, green: 0.50, blue: 0.24, alpha: 1), dark: NSColor(red: 0.42, green: 0.86, blue: 0.54, alpha: 1))
    static let warn = Color(light: NSColor(red: 0.72, green: 0.38, blue: 0.00, alpha: 1), dark: NSColor(red: 1.00, green: 0.72, blue: 0.32, alpha: 1))

    // One drawing for the app icon and the menu bar glyph, on a 256 grid with y pointing down.
    static func pointer(in r: CGRect, dx: CGFloat = 0, dy: CGFloat = 0) -> CGPath {
        path([(126, 98), (126, 177), (146, 158), (158, 189), (173, 182), (161, 153), (189, 148)], in: r, dx: dx, dy: dy)
    }

    private static func path(_ points: [(CGFloat, CGFloat)], in r: CGRect, dx: CGFloat, dy: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.addLines(between: points.map { CGPoint(x: r.minX + r.width * ($0.0 + dx) / 256, y: r.maxY - r.height * ($0.1 + dy) / 256) })
        p.closeSubpath()
        return p
    }

    static func arc(in r: CGRect) -> CGPath {
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + r.width * x / 256, y: r.maxY - r.height * y / 256) }
        let p = CGMutablePath()
        p.move(to: at(74, 156))
        p.addCurve(to: at(182, 88), control1: at(78, 112), control2: at(136, 72))
        return p
    }

    static func icon(_ size: CGFloat, margin: Bool = true) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { full in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            let rect = margin ? full.insetBy(dx: size * 100 / 1024, dy: size * 100 / 1024) : full
            let tile = RoundedRectangle(cornerRadius: rect.width * 0.225, style: .continuous).path(in: rect).cgPath
            let space = CGColorSpaceCreateDeviceRGB()
            if margin {
                c.saveGState()
                c.setShadow(offset: CGSize(width: 0, height: -size * 0.01), blur: size * 0.025, color: NSColor.black.withAlphaComponent(0.28).cgColor)
                c.addPath(tile); c.setFillColor(NSColor.white.cgColor); c.fillPath()
                c.restoreGState()
            }
            c.saveGState()
            c.addPath(tile); c.clip()
            let colors = [NSColor(red: 0.06, green: 0.62, blue: 0.99, alpha: 1), NSColor(red: 0.45, green: 0.68, blue: 0.99, alpha: 1), NSColor(red: 0.96, green: 0.70, blue: 0.91, alpha: 1)].map(\.cgColor)
            c.drawLinearGradient(CGGradient(colorsSpace: space, colors: colors as CFArray, locations: [0, 0.5, 1])!,
                                 start: CGPoint(x: rect.minX, y: rect.minY), end: CGPoint(x: rect.maxX, y: rect.maxY), options: [])
            let shine = [NSColor.white.withAlphaComponent(0.26).cgColor, NSColor.white.withAlphaComponent(0).cgColor]
            c.drawLinearGradient(CGGradient(colorsSpace: space, colors: shine as CFArray, locations: [0, 1])!,
                                 start: CGPoint(x: rect.midX, y: rect.maxY), end: CGPoint(x: rect.midX, y: rect.midY), options: [])
            // The drawing sits a little low and small on its grid: enlarge it around the middle.
            let art = rect.insetBy(dx: -rect.width * 0.13, dy: -rect.height * 0.13).offsetBy(dx: -rect.width * 0.02, dy: rect.height * 0.045)
            c.setLineCap(.round); c.setLineJoin(.round)
            c.addPath(arc(in: art)); c.setStrokeColor(NSColor.white.withAlphaComponent(0.72).cgColor); c.setLineWidth(art.width * 12 / 256); c.strokePath()
            c.setShadow(offset: CGSize(width: 0, height: -size * 0.012), blur: size * 0.035, color: NSColor(red: 0.1, green: 0.2, blue: 0.5, alpha: 0.35).cgColor)
            c.addPath(pointer(in: art)); c.setFillColor(NSColor.white.cgColor); c.setStrokeColor(NSColor.white.cgColor); c.setLineWidth(art.width * 6 / 256)
            c.drawPath(using: .fillStroke)
            c.restoreGState()
            return true
        }
    }

    enum Glyph { case ready, working, paused, attention }

    /// Menu bar image: a template, so macOS colours it for any wallpaper.
    static func glyph(_ kind: Glyph, size: CGFloat = 18) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { full in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            let u = size / 18
            // The drawing covers 74...189 by 76...189 of its grid: scale that to the 15 points that menu bar icons fill.
            let scale = 15 * u / 116
            let art = CGRect(x: 1.5 * u - 74 * scale, y: full.maxY - 1.2 * u - 256 * scale + 76 * scale, width: 256 * scale, height: 256 * scale)
            c.setFillColor(.black); c.setStrokeColor(.black); c.setLineCap(.round); c.setLineJoin(.round)
            c.addPath(arc(in: art)); c.setLineWidth(1.6 * u); c.strokePath()
            c.addPath(pointer(in: art)); c.setLineWidth(1.0 * u); c.drawPath(using: .fillStroke)
            if kind != .ready {
                let r: CGFloat = kind == .working ? 2.6 : 3.9
                let badge = CGRect(x: full.minX + 0.4 * u, y: full.minY + 0.4 * u, width: r * 2 * u, height: r * 2 * u)
                c.setBlendMode(.clear); c.fillEllipse(in: badge.insetBy(dx: -1.3 * u, dy: -1.3 * u))
                c.setBlendMode(.normal); c.fillEllipse(in: badge)
                c.setBlendMode(.clear)
                if kind == .paused {
                    for x in [-1.9, 0.6] { c.fill(CGRect(x: badge.midX + x * u, y: badge.midY - 1.9 * u, width: 1.3 * u, height: 3.8 * u)) }
                } else if kind == .attention {
                    c.fill(CGRect(x: badge.midX - 0.65 * u, y: badge.midY - 0.5 * u, width: 1.3 * u, height: 3.1 * u))
                    c.fill(CGRect(x: badge.midX - 0.65 * u, y: badge.midY - 2.5 * u, width: 1.3 * u, height: 1.3 * u))
                }
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    /// A round, coloured symbol like the ones in the Wi-Fi and Focus menus.
    static func disc(_ symbol: String, _ color: NSColor?, size: CGFloat = 24) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { r in
            (color ?? NSColor.labelColor.withAlphaComponent(0.13)).setFill()
            NSBezierPath(ovalIn: r).fill()
            let tint: NSColor = color == nil ? .labelColor.withAlphaComponent(0.75) : .white
            let config = NSImage.SymbolConfiguration(pointSize: size * 0.48, weight: .semibold).applying(.init(paletteColors: [tint]))
            if let s = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config) {
                s.draw(in: CGRect(x: r.midX - s.size.width / 2, y: r.midY - s.size.height / 2, width: s.size.width, height: s.size.height))
            }
            return true
        }
    }
}
