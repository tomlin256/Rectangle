/// AppIconTests.swift

import XCTest
@testable import Rectangle

/// The app and the menu bar carry this fork's icon, a Z made of three zones: two bars and a diagonal.
final class AppIconTests: XCTestCase {

    /// The colour at a point of the image, given from its top left corner as a fraction of its size.
    private func color(of image: NSImage, x: CGFloat, y: CGFloat) throws -> NSColor {
        let side = 176
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                                                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        return try XCTUnwrap(bitmap.colorAt(x: Int(x * CGFloat(side)), y: Int(y * CGFloat(side))))
    }

    func testTheMenuBarImageIsTheZ() throws {
        let image = try XCTUnwrap(NSImage(named: "StatusTemplate"))
        XCTAssertTrue(image.isTemplate)
        XCTAssertEqual(image.size, NSSize(width: 22, height: 22))
        for (x, y) in [(0.5, 0.23), (0.5, 0.5), (0.5, 0.77)] {
            XCTAssertGreaterThan(try color(of: image, x: x, y: y).alphaComponent, 0.9, "ink at \(x), \(y)")
        }
        for (x, y) in [(0.2, 0.42), (0.8, 0.58), (0.05, 0.5)] {
            XCTAssertLessThan(try color(of: image, x: x, y: y).alphaComponent, 0.1, "no ink at \(x), \(y)")
        }
    }

    func testTheAppIconsZonesAreOrange() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "AppIcon", withExtension: "icns"))
        let image = try XCTUnwrap(NSImage(contentsOf: url))
        for y in [0.316, 0.5, 0.684] {
            let color = try color(of: image, x: 0.5, y: y)
            XCTAssertGreaterThan(color.redComponent, color.blueComponent + 0.3, "at \(y) of the height: \(color)")
        }
    }
}
