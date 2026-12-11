import SwiftUI

// An approximation of each app's screen furniture, to show what it may cover. Never exported.
struct SocialOverlay: View {
    let format: ExportFormat
    private var rail: [String] {
        switch format {
        case .tiktok: return ["person.crop.circle", "heart.fill", "ellipsis.bubble.fill", "bookmark.fill", "arrowshape.turn.up.right.fill"]
        case .instagram: return ["heart", "bubble.right", "paperplane", "ellipsis"]
        case .facebook: return ["hand.thumbsup.fill", "bubble.left.fill", "arrowshape.turn.up.right.fill", "ellipsis"]
        case .x: return ["bubble.left", "arrow.2.squarepath", "heart", "bookmark", "square.and.arrow.up"]
        default: return []
        }
    }
    private var title: String {
        switch format {
        case .tiktok: return "Following  |  For You"
        case .instagram, .facebook: return "Reels"
        default: return ""
        }
    }
    var body: some View {
        GeometryReader { g in
            let u = g.size.width / 100
            ZStack {
                if format == .whatsapp {
                    VStack(alignment: .leading, spacing: 3 * u) {
                        Capsule().frame(height: u)
                        Label("My status · now", systemImage: "person.crop.circle.fill")
                        Spacer()
                        Label("Reply", systemImage: "chevron.up").frame(maxWidth: .infinity)
                    }.padding(4 * u)
                } else if !rail.isEmpty {
                    VStack { Text(title).bold(); Spacer() }.padding(5 * u)
                    VStack(spacing: 6 * u) {
                        ForEach(rail, id: \.self) { Image(systemName: $0).font(.system(size: 8 * u)) }
                    }.padding(4 * u).padding(.bottom, 14 * u).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    VStack(alignment: .leading, spacing: 2 * u) {
                        Label("yourname", systemImage: "person.crop.circle.fill").bold()
                        Text("Your caption appears here…")
                        Label("Original audio", systemImage: "music.note")
                    }.padding(4 * u).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                }
            }
            .font(.system(size: max(8, 4 * u))).foregroundStyle(.white).shadow(color: .black.opacity(0.7), radius: 2)
        }.allowsHitTesting(false)
    }
}

struct Screen: View {
    @EnvironmentObject var ed: Editor
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .bottom) {
                Captions(clock: ed.clock).padding(.bottom, g.size.height * (g.size.height > g.size.width ? 0.18 : 0.04))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                if ed.chrome { SocialOverlay(format: ed.format) }
            }
        }.allowsHitTesting(false)
    }
}
