import Foundation
import Testing
@testable import WorkbenchFeature

struct ClipboardPanelLayoutTests {
    @Test(arguments: [CGRect(x: 0, y: 24, width: 1920, height: 1032),
                      CGRect(x: 0, y: 0, width: 768, height: 512),
                      CGRect(x: -1024, y: -800, width: 800, height: 600),
                      CGRect(x: 1600, y: 900, width: 640, height: 480)])
    func panelFitsEntireVisibleAreaIncludingNegativeOrigins(_ screen: CGRect) throws {
        let frame = try #require(ClipboardPanelLayout.frame(in: screen))
        let safe = screen.insetBy(dx: 24, dy: 24)
        #expect(safe.contains(frame))
        #expect(frame.width <= 860 && frame.height <= 540)
        #expect(frame.midX == safe.midX && frame.midY == safe.midY)
        #expect(frame.width >= 592 && frame.height >= 432)
    }
    @Test func roomyScreenPreservesDefaultAndSmallScreenShrinksBothDimensions() throws {
        let standard = try #require(ClipboardPanelLayout.frame(in: CGRect(x: 0, y: 0, width: 1440, height: 900)))
        #expect(standard.size == CGSize(width: 860, height: 540))
        let compact = try #require(ClipboardPanelLayout.frame(in: CGRect(x: 0, y: 0, width: 768, height: 512)))
        #expect(compact == CGRect(x: 24, y: 24, width: 720, height: 464))
    }
    @Test func geometryChangesPreserveDraggedTopUntilScreenRequiresClamping() throws {
        let current = CGRect(x: 100, y: 100, width: 860, height: 540)
        #expect(ClipboardPanelLayout.frame(in: CGRect(x: 0, y: 0, width: 1440, height: 900), preserving: current) == current)
        let shifted = CGRect(x: -1000, y: -600, width: 800, height: 560)
        let clamped = try #require(ClipboardPanelLayout.frame(in: shifted, preserving: current))
        #expect(shifted.insetBy(dx: 24, dy: 24).contains(clamped))
        #expect(clamped == CGRect(x: -976, y: -576, width: 752, height: 512))
    }
    @Test func invalidAndNonfiniteScreensCannotPlaceAPanel() {
        for frame in [CGRect.zero, CGRect(x: 0, y: 0, width: 48, height: 500),
                      CGRect(x: 0, y: 0, width: 500, height: 48),
                      CGRect(x: CGFloat.nan, y: 0, width: 800, height: 600),
                      CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 600)] {
            #expect(ClipboardPanelLayout.frame(in: frame) == nil)
        }
    }
    @Test func historyColumnLeavesRoomForPreviewAtEverySupportedScreenSize() {
        for width: CGFloat in [592, 720, 752, 860] {
            let history = ClipboardPanelLayout.historyWidth(for: width)
            #expect(history <= 334 && history < width * 0.5)
            #expect(width - history >= 360)
        }
        #expect(ClipboardPanelLayout.historyWidth(for: .nan) == 0)
        #expect(ClipboardPanelLayout.historyWidth(for: -1) == 0)
    }
}
