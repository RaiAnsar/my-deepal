// Signature artwork and airflow by Malik Zaka. See README for attribution.
import SwiftUI

/// Right-hand-drive cabin. Vent airflow shows only while the car reports climate running.
struct CabinArtwork: View {
    let airflow: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Vent positions below are in the pixels of cabin-rhd.jpg.
    private static let size = CGSize(width: 1619, height: 971)

    var body: some View {
        ZStack {
            Image("CabinRHD").resizable()
            if airflow {
                Canvas { context, size in Self.air(&context, size) }
                    .blur(radius: 1.2)
                    .phaseAnimator(reduceMotion ? [1.0] : [0.55, 1.0]) { view, phase in view.opacity(phase) } animation: { _ in .easeInOut(duration: 1.4) }
            }
        }
        .aspectRatio(Self.size, contentMode: .fit)
        .mask { RoundedRectangle(cornerRadius: 40).padding(16).blur(radius: 14) }
        .accessibilityElement()
        .accessibilityLabel(airflow ? "Cabin, air flowing from the vents" : "Cabin, no airflow")
    }

    private static func air(_ c: inout GraphicsContext, _ size: CGSize) {
        c.scaleBy(x: size.width / Self.size.width, y: size.height / Self.size.height)
        let teal = Color(red: 0.24, green: 0.88, blue: 0.83)
        func jet(_ from: CGPoint, _ to: CGPoint) {
            for i in -2...2 {
                let spread = CGFloat(i)
                let start = CGPoint(x: from.x + spread * 17, y: from.y)
                let end = CGPoint(x: to.x + spread * 44, y: to.y - abs(spread) * 11)
                let ray = Path { p in
                    p.addLines([CGPoint(x: start.x - 5, y: start.y), CGPoint(x: start.x + 5, y: start.y),
                                CGPoint(x: end.x + 11, y: end.y), CGPoint(x: end.x - 11, y: end.y)])
                    p.closeSubpath()
                }
                c.fill(ray, with: .linearGradient(Gradient(colors: [teal.opacity(0.95), teal.opacity(0)]), startPoint: start, endPoint: end))
            }
        }
        jet(CGPoint(x: 272, y: 452), CGPoint(x: 205, y: 665))
        jet(CGPoint(x: 1356, y: 452), CGPoint(x: 1420, y: 665))
        jet(CGPoint(x: 752, y: 566), CGPoint(x: 640, y: 770))
        jet(CGPoint(x: 872, y: 566), CGPoint(x: 984, y: 770))
    }
}
