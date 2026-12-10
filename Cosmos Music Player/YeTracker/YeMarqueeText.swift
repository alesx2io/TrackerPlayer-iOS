import SwiftUI

/// Una riga di testo che, se non ci sta, scorre piano fino alla fine e torna indietro — solo
/// mentre la lista è ferma: appena si scorre torna al suo posto (con i puntini). Così si leggono
/// le informazioni sotto le copertine senza aprire l'era.
struct YeMarqueeText: View {
    let text: String
    @State private var scroll = YeScrollActivity.shared
    @State private var textWidth: CGFloat = 0
    @State private var boxWidth: CGFloat = 0
    @State private var offset: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var overflow: CGFloat { max(0, textWidth - boxWidth) }
    private var animating: Bool { overflow > 1 && !scroll.isScrolling && !reduceMotion }

    var body: some View {
        // Il testo normale (con i puntini) dà altezza e larghezza; sopra, la copia che scorre.
        Text(text)
            .lineLimit(1)
            .opacity(animating ? 0 : 1)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { boxWidth = $0 }
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .leading) {
                Text(text)
                    .lineLimit(1)
                    .fixedSize()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { textWidth = $0 }
                    .offset(x: offset)
                    .opacity(animating ? 1 : 0)
            }
            .clipped()
            .task(id: animating) {
                guard animating else {
                    offset = 0
                    return
                }
                let duration = Double(overflow) / 28   // ~28 punti al secondo, come su Android
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(1500))
                    guard !Task.isCancelled else { return }
                    withAnimation(.linear(duration: duration)) { offset = -overflow }
                    try? await Task.sleep(for: .seconds(duration + 1.6))
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeInOut(duration: 0.35)) { offset = 0 }
                    try? await Task.sleep(for: .milliseconds(400))
                }
            }
    }
}
