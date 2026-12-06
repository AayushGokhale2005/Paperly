import Foundation
import PencilKit

/// Independent geometric behavior; not Goodnotes' private gesture algorithm.
enum StrokeEditing {
    static func scribbleReplacement(before: PKDrawing, after: PKDrawing, duration: TimeInterval, includeHighlighter: Bool) -> PKDrawing? {
        guard after.strokes.count == before.strokes.count + 1, let gesture = after.strokes.last,
              isPen(gesture.ink.inkType),
              Array(after.strokes.dropLast()).elementsEqual(before.strokes, by: { $0.randomSeed == $1.randomSeed && $0.renderBounds == $1.renderBounds }) else { return nil }
        let points = gesture.path.interpolatedPoints(by: .distance(3)).prefix(4096).map {
            let location = $0.location.applying(gesture.transform)
            return ScribblePoint(x: location.x, y: location.y)
        }
        guard let region = ScribbleGestureDetector.region(for: points, duration: duration) else { return nil }
        let rect = CGRect(x: region.minX - 4, y: region.minY - 4, width: region.width + 8, height: region.height + 8)
        let remaining = before.strokes.filter { stroke in
            guard isPen(stroke.ink.inkType) || (includeHighlighter && stroke.ink.inkType == .marker), stroke.renderBounds.intersects(rect) else { return true }
            // Hit-test actual centerlines, not merely overlapping bounding boxes.
            return !stroke.path.interpolatedPoints(by: .distance(4)).prefix(8192).contains { point in
                let location = point.location.applying(stroke.transform)
                return region.contains(ScribblePoint(x: location.x, y: location.y), tolerance: 4)
            }
        }
        guard remaining.count < before.strokes.count else { return nil }
        return PKDrawing(strokes: remaining)
    }
    private static func isPen(_ type: PKInk.InkType) -> Bool { type == .pen || type == .fountainPen || type == .monoline }
}

/// Geometric presets become ordinary PencilKit ink, keeping lasso, erasing,
/// undo, serialization and PDF export on the same path as handwriting.
enum NotebookShape: String, CaseIterable, Identifiable {
    case line = "Line", arrow = "Arrow", rectangle = "Rectangle", square = "Square"
    case ellipse = "Oval", circle = "Circle", triangle = "Triangle"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .line: "line.diagonal"
        case .arrow: "arrow.up.right"
        case .rectangle: "rectangle"
        case .square: "square"
        case .ellipse: "oval"
        case .circle: "circle"
        case .triangle: "triangle"
        }
    }
    func paths(from start: CGPoint, to end: CGPoint) -> [[CGPoint]] {
        guard [start.x, start.y, end.x, end.y].allSatisfy(\.isFinite),
              hypot(end.x - start.x, end.y - start.y) >= 8 else { return [] }
        if self == .line { return [[start, end]] }
        if self == .arrow {
            let angle = atan2(end.y - start.y, end.x - start.x)
            let length = min(22, hypot(end.x - start.x, end.y - start.y) * 0.3)
            return [[start, end], [CGPoint(x: end.x - length * cos(angle - .pi / 6), y: end.y - length * sin(angle - .pi / 6)), end],
                    [CGPoint(x: end.x - length * cos(angle + .pi / 6), y: end.y - length * sin(angle + .pi / 6)), end]]
        }
        var box = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
        guard box.width >= 8, box.height >= 8 else { return [] }
        if self == .circle || self == .square {
            let side = min(box.width, box.height)
            box = CGRect(x: end.x >= start.x ? start.x : start.x - side,
                         y: end.y >= start.y ? start.y : start.y - side, width: side, height: side)
        }
        if self == .ellipse || self == .circle {
            return [(0...64).map { index in
                let angle = CGFloat(index) * .pi * 2 / 64
                return CGPoint(x: box.midX + cos(angle) * box.width / 2, y: box.midY + sin(angle) * box.height / 2)
            }]
        }
        let corners = self == .triangle
            ? [CGPoint(x: box.midX, y: box.minY), CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY)]
            : [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY), CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY)]
        return corners.indices.map { [corners[$0], corners[($0 + 1) % corners.count]] }
    }
    func strokes(from start: CGPoint, to end: CGPoint, color: UIColor, width: Double) -> [PKStroke] {
        let size = CGFloat(min(12, max(0.5, width)))
        return paths(from: start, to: end).map { points in
            let samples = points.enumerated().map { index, point in
                PKStrokePoint(location: point, timeOffset: Double(index) / 60,
                    size: CGSize(width: size, height: size), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
            }
            // Use the baseline pen ink so older iPadOS versions preserve the same
            // ink type on disk; fixed point sizes keep these geometric strokes uniform.
            return PKStroke(ink: PKInk(.pen, color: PaperInk.color(color)),
                path: PKStrokePath(controlPoints: samples, creationDate: Date()))
        }
    }
}
