import SwiftUI

struct Flat: ButtonStyle {
    var filled = false
    func makeBody(configuration: Configuration) -> some View { FlatBody(c: configuration, filled: filled) }
}
private struct FlatBody: View {
    let c: ButtonStyle.Configuration, filled: Bool
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        c.label.font(.system(size: 12, weight: .medium))
            .padding(.horizontal, filled ? 16 : 8).padding(.vertical, 6)
            .foregroundStyle(filled ? Color.black : Color.white.opacity(hover ? 1 : 0.8))
            .background(filled ? Color.teal.opacity(hover ? 1 : 0.85) : Color.white.opacity(hover && enabled ? 0.1 : 0), in: Capsule())
            .opacity(enabled ? 1 : 0.3).scaleEffect(c.isPressed ? 0.95 : 1)
            .contentShape(Capsule())
            .onHover { hover = $0; if $0 && enabled { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() } }
    }
}

struct FlatSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var done: () -> Void = {}
    var body: some View {
        GeometryReader { g in
            let span = max(range.upperBound - range.lowerBound, 0.0001)
            let w = max(g.size.width - 10, 1)
            let x = w * min(max((value - range.lowerBound) / span, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.12)).frame(height: 3)
                Capsule().fill(.teal).frame(width: x + 5, height: 3)
                RoundedRectangle(cornerRadius: 3).fill(.white).frame(width: 10, height: 16).offset(x: x)
            }
            .frame(maxHeight: .infinity).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    NSCursor.closedHand.set()
                    value = range.lowerBound + span * min(max((v.location.x - 5) / w, 0), 1)
                }
                .onEnded { _ in NSCursor.openHand.set(); done() })
            .onHover { if $0 { NSCursor.openHand.set() } else { NSCursor.arrow.set() } }
        }.frame(height: 20)
    }
}
