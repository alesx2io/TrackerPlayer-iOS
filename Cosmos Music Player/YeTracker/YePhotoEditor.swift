import SwiftUI

/// Editor della foto di sfondo, come quello della schermata di blocco: si pizzica per ingrandire,
/// si trascina per spostare, e si vede subito come sarà l'app sopra la foto.
struct YePhotoEditor: View {
    var image: UIImage
    @Environment(\.dismiss) private var dismiss
    @AppStorage(YePrefs.photoScale) private var storedScale = 1.0
    @AppStorage(YePrefs.photoOffsetX) private var storedX = 0.0
    @AppStorage(YePrefs.photoOffsetY) private var storedY = 0.0
    @AppStorage(YePrefs.photoParallax) private var parallax = false
    @AppStorage(YePrefs.photoBlur) private var blur = 0.35
    @AppStorage(YePrefs.photoDim) private var dim = 0.35

    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero
    @State private var showUI = true

    var body: some View {
        // Le dimensioni di tutto lo schermo (la foto lo riempie) e i pulsanti dentro l'area sicura,
        // sotto la barra di stato (prima finivano sopra ora e batteria).
        GeometryReader { geo in
            let full = CGSize(width: geo.size.width + geo.safeAreaInsets.leading + geo.safeAreaInsets.trailing,
                              height: geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom)
            ZStack {
                ZStack {
                    Color.black
                    YePositionedPhoto(image: image, blur: blur * 0.5, scaleOverride: scale, offsetOverride: offset)
                    Color.black.opacity(dim * 0.8)
                    if showUI { previewChrome.transition(.opacity) }
                }
                .ignoresSafeArea()

                VStack {
                    HStack {
                        Button("Annulla") { dismiss() }
                            .modifier(YeEditorButton())
                        Spacer()
                        Button("Fine") {
                            storedScale = scale
                            storedX = offset.width / max(full.width, 1)
                            storedY = offset.height / max(full.height, 1)
                            dismiss()
                        }
                        .fontWeight(.semibold)
                        .modifier(YeEditorButton())
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    Text("Pizzica e trascina per posizionare")
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.top, 6)
                    Spacer()
                    HStack(spacing: 12) {
                        Button {
                            withAnimation(.spring) { parallax.toggle() }
                        } label: {
                            Label("Prospettiva", systemImage: parallax ? "move.3d" : "rectangle")
                        }
                        .modifier(YeEditorButton(active: parallax))
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) { showUI.toggle() }
                        } label: {
                            Label(showUI ? "Nascondi anteprima" : "Mostra anteprima", systemImage: showUI ? "eye.slash" : "eye")
                        }
                        .modifier(YeEditorButton())
                        Button {
                            withAnimation(.spring) { scale = 1; baseScale = 1; offset = .zero; baseOffset = .zero }
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                        }
                        .modifier(YeEditorButton())
                        .accessibilityLabel(Text("Ripristina"))
                    }
                    .padding(.bottom, 8)
                }
                .foregroundStyle(.white)
            }
            .contentShape(Rectangle())
            .gesture(
                SimultaneousGesture(
                    MagnifyGesture()
                        .onChanged { v in scale = min(4, max(1, baseScale * v.magnification)) }
                        .onEnded { _ in baseScale = scale },
                    DragGesture()
                        .onChanged { v in
                            offset = CGSize(width: baseOffset.width + v.translation.width,
                                            height: baseOffset.height + v.translation.height)
                        }
                        .onEnded { _ in baseOffset = offset }
                )
            )
            .onAppear {
                scale = storedScale
                baseScale = storedScale
                offset = CGSize(width: storedX * full.width, height: storedY * full.height)
                baseOffset = offset
            }
        }
    }

    /// Un'idea di come sarà l'app: titolo, una riga di copertine e la barra delle schede.
    private var previewChrome: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer().frame(height: 120)
            Text("Tracker").font(.largeTitle.bold()).foregroundStyle(.white)
            HStack(spacing: 12) {
                ForEach(0..<2, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(.white.opacity(0.18))
                        .aspectRatio(1, contentMode: .fit)
                }
            }
            Spacer()
            Capsule()
                .fill(.ultraThinMaterial)
                .frame(height: 62)
                .overlay {
                    HStack {
                        ForEach(["opticaldisc.fill", "house.fill", "square.stack.fill", "magnifyingglass"], id: \.self) {
                            Image(systemName: $0).frame(maxWidth: .infinity)
                        }
                    }
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.85))
                }
                .padding(.bottom, 96)
        }
        .padding(.horizontal, 20)
        .allowsHitTesting(false)
    }
}

private struct YeEditorButton: ViewModifier {
    var active = false
    func body(content: Content) -> some View {
        content
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(active ? AnyShapeStyle(Color.white.opacity(0.3)) : AnyShapeStyle(.ultraThinMaterial), in: Capsule())
    }
}
