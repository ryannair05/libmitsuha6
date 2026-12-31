import CoreGraphics

extension CGMutablePath {
    /// Continues from the first point through the others, leaving and entering
    /// each one horizontally.
    func addWave(through points: UnsafePointer<CGPoint>, count: Int) {
        for index in stride(from: 1, to: count, by: 1) {
            let start = points[index - 1]
            let end = points[index]
            let middle = CGPoint(x: (start.x + end.x) / 2,
                                 y: (start.y + end.y) / 2)
            addQuadCurve(to: middle,
                         control: CGPoint(x: (start.x + middle.x) / 2, y: start.y))
            addQuadCurve(to: end,
                         control: CGPoint(x: (middle.x + end.x) / 2, y: end.y))
        }
    }
}
