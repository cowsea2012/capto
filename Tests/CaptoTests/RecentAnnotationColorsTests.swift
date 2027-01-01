import AppKit
import DocumentStore
import EditorCore
import MacPlatform
import Testing
@testable import Capto

@MainActor struct RecentAnnotationColorsTests {
    @Test func keepsTenDistinctSwatchesInUsageOrderAcrossReloads() throws {
        let domain = "Capto.RecentColorsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        var history = RecentAnnotationColors(defaults: defaults)
        let colors = (1...11).map { Color(Double($0) / 20, 0.2, 0.7) }
        for color in colors { history.record(color) }
        #expect(history.colors == Array(colors.suffix(10).reversed()))
        history.record(Color(.nan, 0, 0))
        let reused = Color(colors[4].r, colors[4].g + 0.00001, colors[4].b)
        history.record(reused)
        #expect(history.colors.first == reused)
        #expect(history.colors.filter { $0.swatchID == reused.swatchID }.count == 1)
        #expect(history.colors.count == 10)
        #expect(RecentAnnotationColors(defaults: defaults).colors == history.colors)
    }

    @Test func colorWellAndSwatchShareTheSelectedAnnotationStylePath() throws {
        _ = NSApplication.shared
        let domain = "Capto.RecentColorsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        let controller = AppController()
        let recoveryRoot = FileManager.default.temporaryDirectory.appendingPathComponent(domain)
        controller.recovery = RecoveryStore(root: recoveryRoot)
        controller.stylePreferences = defaults
        controller.buildWindow()
        defer {
            controller.recoveryTimer?.invalidate()
            controller.window.delegate = nil
            controller.window.close()
            try? FileManager.default.removeItem(at: recoveryRoot)
            defaults.removePersistentDomain(forName: domain)
        }
        controller.loadFixture()
        controller.window.contentView?.layoutSubtreeIfNeeded()
        controller.fitImage()
        func event(_ type: NSEvent.EventType, point: Point) throws -> NSEvent {
            let location = controller.canvas.convert(controller.canvas.viewPoint(point), to: nil)
            return try #require(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: 0,
                                                   windowNumber: controller.window.windowNumber, context: nil,
                                                   eventNumber: 0, clickCount: 1, pressure: 1))
        }
        let start = Point(40, 45), end = Point(110, 150)
        controller.canvas.mouseDown(with: try event(.leftMouseDown, point: start))
        controller.canvas.mouseDragged(with: try event(.leftMouseDragged, point: end))
        controller.canvas.mouseUp(with: try event(.leftMouseUp, point: end))
        #expect(controller.session.history?.undoName == "新增箭頭")
        #expect(RecentAnnotationColors(defaults: defaults).colors == [.pink])
        controller.chooseTool(.arrow)
        let sidebar = controller.toolSidebar
        func views(in root: NSView) -> [NSView] { [root] + root.subviews.flatMap { views(in: $0) } }
        let well = try #require(views(in: sidebar).compactMap { $0 as? NSColorWell }.first)
        let action = try #require(well.action)
        let colors = (1...11).map { Color(Double($0) / 20, 0.2, 0.7) }
        for color in colors {
            well.color = color.nsColor
            #expect(NSApp.sendAction(action, to: well.target, from: well))
        }
        let history = RecentAnnotationColors(defaults: defaults).colors
        #expect(history.map(\.swatchID) == colors.suffix(10).reversed().map(\.swatchID))
        let targetColor = try #require(history.dropFirst(4).first)
        controller.window.contentView?.layoutSubtreeIfNeeded()
        sidebar.layoutSubtreeIfNeeded()
        let swatches = views(in: sidebar).compactMap { $0 as? RecentColorSwatch }
        #expect(swatches.count == 10)
        let rects = swatches.map { $0.convert($0.bounds, to: sidebar) }
        #expect(rects.allSatisfy { $0.width >= 30 && $0.height >= 24 && $0.minX >= 0 && $0.maxX <= sidebar.bounds.width })
        #expect(Set(rects.map(\.minY)).count == 2)
        let previous = try #require(controller.session.document?.objects.first)
        controller.canvas.selected = previous.id
        let swatch = try #require(swatches.first { $0.color.swatchID == targetColor.swatchID })
        swatch.performClick(nil)
        #expect(swatch.active)
        let updated = try #require(controller.session.document?.objects.first)
        #expect(updated.style.color == targetColor)
        #expect(updated.style.width == previous.style.width && updated.points == previous.points)
        #expect(RecentAnnotationColors(defaults: defaults).colors.first == targetColor)
        controller.session.undo()
        #expect(controller.session.document?.objects.first == previous)
        controller.chooseTool(.crop)
        #expect(swatches.allSatisfy { $0.window == nil || $0.isHiddenOrHasHiddenAncestor })
    }
}
