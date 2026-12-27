import SwiftUI

struct MilkCarton: View {
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 110, y: size.height / 110)
            let outline = StrokeStyle(lineWidth: 2.35, lineCap: .round, lineJoin: .round)
            func lines(_ points: [(CGFloat, CGFloat)]) -> Path {
                Path { path in path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) }) }
            }
            let body = lines([(21, 29), (35, 13), (35, 5), (77, 5), (78, 13), (91, 29),
                              (91, 91), (67, 104), (21, 93), (21, 29)])
            context.stroke(body, with: .color(Paper.chalk), style: StrokeStyle(lineWidth: 8, lineJoin: .round))
            context.fill(body, with: .color(Paper.cream))
            let side = lines([(68, 31), (78, 13), (91, 29), (91, 91), (67, 104), (68, 31)])
            context.fill(side, with: .color(Paper.sun))
            context.stroke(body, with: .color(Paper.print), style: outline)
            context.stroke(side, with: .color(Paper.print), style: outline)
            let wave = Path { path in
                path.move(to: CGPoint(x: 21, y: 74))
                path.addCurve(to: CGPoint(x: 50, y: 79), control1: CGPoint(x: 33, y: 61), control2: CGPoint(x: 36, y: 90))
                path.addQuadCurve(to: CGPoint(x: 67, y: 81), control: CGPoint(x: 61, y: 72))
                path.addLine(to: CGPoint(x: 67, y: 104))
                path.addLine(to: CGPoint(x: 21, y: 93))
            }
            context.fill(wave, with: .color(Paper.print))
            let creases: [[(CGFloat, CGFloat)]] = [
                [(21, 29), (68, 32), (91, 29)], [(35, 13), (78, 13)], [(78, 14), (81, 25)],
                [(68, 32), (81, 25), (91, 29)], [(41, 9), (73, 9)], [(74, 77), (84, 70)],
                [(74, 83), (84, 76)], [(74, 89), (84, 82)], [(29, 54), (29, 45), (33, 51), (37, 45), (37, 55)],
                [(42, 46), (42, 56)], [(47, 47), (47, 57), (52, 58)], [(56, 48), (56, 59)],
                [(62, 49), (56, 53), (62, 60)], [(36, 63), (49, 65)]
            ]
            for crease in creases { context.stroke(lines(crease), with: .color(Paper.print), style: outline) }
        }
        .aspectRatio(1, contentMode: .fit)
        .rotationEffect(.degrees(-10))
        .shadow(color: .black.opacity(0.24), radius: 3, y: 4)
        .accessibilityHidden(true)
    }
}
