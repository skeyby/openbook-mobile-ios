import SwiftUI
import OpenBookCore

struct PostImageSelection: Identifiable {
    let id: String
    let url: URL
    let description: String
    var exif: MediaExif? = nil
}

extension View {
    @ViewBuilder
    func imageViewer(selection: Binding<PostImageSelection?>) -> some View {
        #if os(iOS)
        fullScreenCover(item: selection) { PostImageViewer(selection: $0) }
        #else
        sheet(item: selection) { PostImageViewer(selection: $0) }
        #endif
    }
}

/// Full-size attachments and profile photos share gestures, accessibility and loading states.
struct PostImageViewer: View {
    let selection: PostImageSelection
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showDetails = false
    @State private var dragOffset: CGFloat = 0
    @State private var retryID = UUID()
    @State private var zoom = ImageZoom()
    @State private var imageSize: CGSize = .zero
    @State private var pinchStart: ImageZoom?
    @State private var panStart: CGSize?
    @State private var panWasZoomed = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            GeometryReader { geometry in
                AsyncImage(url: selection.url) { phase in
                    switch phase {
                    case .success(let image):
                        zoomableImage(image, viewport: geometry.size)
                    case .failure:
                        VStack(spacing: 16) {
                            Label(L10n.text("image.unavailable"), systemImage: "photo")
                            Button(L10n.text("action.retry")) { retryID = UUID() }.buttonStyle(.bordered)
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .gesture(dismissGesture)
                    default:
                        ProgressView(L10n.text("image.loading")).tint(.white).foregroundStyle(.white)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                            .gesture(dismissGesture)
                    }
                }
                .id(retryID)
                .frame(width: geometry.size.width, height: geometry.size.height)
                .offset(y: dragOffset)
            }
            .contentShape(Rectangle())
            .clipped()

            HStack(spacing: 10) {
                if let exif = selection.exif, !exif.isEmpty {
                    control(showDetails ? "info.circle.fill" : "info.circle", label: L10n.text("image.exif.title")) {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                            showDetails.toggle()
                        }
                    }
                    .accessibilityAddTraits(showDetails ? .isSelected : [])
                    #if os(macOS)
                    .popover(isPresented: $showDetails, arrowEdge: .bottom) {
                        PhotoDetails(exif: exif)
                            .frame(width: 336)
                    }
                    #endif
                }
                control("xmark", label: L10n.text("image.close")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)
        }
        #if os(iOS)
        .overlay(alignment: .bottom) {
            if showDetails, let exif = selection.exif {
                GeometryReader { proxy in
                    PhotoDetails(exif: exif)
                        .frame(maxWidth: 480, maxHeight: max(0, proxy.size.height - 92), alignment: .bottom)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
                .transition(.opacity)
            }
        }
        #endif
        .preferredColorScheme(.dark)
        .accessibilityAction(.escape) {
            if showDetails { showDetails = false } else { dismiss() }
        }
        #if os(macOS)
        .frame(minWidth: 480, idealWidth: 900, minHeight: 360, idealHeight: 700)
        #endif
    }

    private func control(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .medium))
                .frame(width: 44, height: 44)
                .background(.ultraThinMaterial, in: Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .accessibilityLabel(label)
        .help(label)
    }

    private func zoomableImage(_ image: Image, viewport: CGSize) -> some View {
        image.resizable().allowedDynamicRange(.high).scaledToFit()
            .background {
                GeometryReader { geometry in
                    Color.clear
                        .onAppear { imageSize = geometry.size }
                        .onChange(of: geometry.size) { _, size in
                            imageSize = size
                            zoom.constrain(imageSize: size, viewport: viewport)
                        }
                }
            }
            .scaleEffect(zoom.scale)
            .offset(zoom.offset)
            .frame(width: viewport.width, height: viewport.height)
            .contentShape(Rectangle())
            .gesture(imageGesture(viewport: viewport))
            .onTapGesture(count: 2) {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                    if zoom.isZoomed { zoom.reset() }
                    else { zoom.magnify(to: 3, imageSize: imageSize, viewport: viewport) }
                }
            }
            .onChange(of: viewport) { _, size in zoom.constrain(imageSize: imageSize, viewport: size) }
            .accessibilityLabel(selection.description)
            .accessibilityValue(L10n.text("image.zoom", Int(zoom.scale * 100)))
            .accessibilityHint(L10n.text("image.gestures"))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: zoom.magnify(to: zoom.scale + 1, imageSize: imageSize, viewport: viewport)
                case .decrement: zoom.magnify(to: zoom.scale - 1, imageSize: imageSize, viewport: viewport)
                @unknown default: break
                }
            }
            .accessibilityAction(named: Text(L10n.text("image.reset"))) { zoom.reset() }
    }

    private func imageGesture(viewport: CGSize) -> some Gesture {
        MagnifyGesture().simultaneously(with: DragGesture(minimumDistance: 16))
            .onChanged { value in
                if let pinch = value.first {
                    if pinchStart == nil { pinchStart = zoom }
                    guard let initial = pinchStart else { return }
                    zoom = initial
                    zoom.magnify(to: initial.scale * pinch.magnification,
                                 anchor: CGPoint(x: (pinch.startAnchor.x - 0.5) * viewport.width,
                                                 y: (pinch.startAnchor.y - 0.5) * viewport.height),
                                 imageSize: imageSize, viewport: viewport)
                    dragOffset = 0
                } else if let drag = value.second, pinchStart == nil {
                    if panStart == nil { panStart = zoom.offset; panWasZoomed = zoom.isZoomed }
                    if panWasZoomed {
                        zoom.pan(from: panStart ?? .zero, translation: drag.translation,
                                 imageSize: imageSize, viewport: viewport)
                    } else { updateDismissDrag(drag) }
                }
            }
            .onEnded { value in
                defer { pinchStart = nil; panStart = nil; panWasZoomed = false }
                // Even a pinch returning to 1x must not be interpreted as a dismiss swipe.
                if pinchStart != nil || value.first != nil || panWasZoomed { dragOffset = 0; return }
                if let drag = value.second { endDismissDrag(drag) }
            }
    }

    private var dismissGesture: some Gesture {
        DragGesture(minimumDistance: 16)
            .onChanged(updateDismissDrag)
            .onEnded(endDismissDrag)
    }

    private func updateDismissDrag(_ value: DragGesture.Value) {
        guard value.translation.height > 0,
              value.translation.height > abs(value.translation.width) else { return }
        dragOffset = value.translation.height
    }

    private func endDismissDrag(_ value: DragGesture.Value) {
        let down = value.translation.height
        let vertical = down > abs(value.translation.width)
        if vertical && (down > 110 || (down > 35 && value.predictedEndTranslation.height > 220)) {
            dismiss()
        } else {
            withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.85)) {
                dragOffset = 0
            }
        }
    }
}

private struct PhotoDetails: View {
    let exif: MediaExif

    var body: some View {
        #if os(iOS)
        ViewThatFits(in: .vertical) {
            content.fixedSize(horizontal: false, vertical: true)
            ScrollView { content }
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.12))
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        #else
        ViewThatFits(in: .vertical) {
            content.fixedSize(horizontal: false, vertical: true)
            ScrollView { content }.frame(height: 420)
        }
        .frame(maxHeight: 420)
        .background(.black.opacity(0.35))
        #endif
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "camera")
                    .font(.title3)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(exif.camera ?? L10n.text("image.exif.title"))
                        .font(.headline)
                        .accessibilityLabel(exif.camera.map { L10n.text("image.exif.camera") + ", " + $0 }
                                            ?? L10n.text("image.exif.title"))
                        .accessibilityAddTraits(.isHeader)
                    if let lens = exif.lens {
                        Text(lens).font(.subheadline).foregroundStyle(.secondary)
                            .accessibilityLabel(L10n.text("image.exif.lens") + ", " + lens)
                    }
                }
            }

            let settings = [exif.focalLength, exif.aperture, exif.shutter, exif.sensitivity].compactMap { $0 }
            if !settings.isEmpty {
                Text(settings.joined(separator: "  ·  "))
                    .font(.subheadline.weight(.medium).monospacedDigit())
                    .accessibilityLabel([
                        exif.focalLength.map { L10n.text("image.exif.focal") + ", " + $0 },
                        exif.aperture.map { L10n.text("image.exif.aperture") + ", " + $0 },
                        exif.shutter.map { L10n.text("image.exif.shutter") + ", " + $0 },
                        exif.sensitivity
                    ].compactMap { $0 }.joined(separator: ". "))
            }
            if exif.equivalent != nil || exif.compensation != nil || exif.flash != nil {
                Divider()
                VStack(spacing: 6) {
                    if let equivalent = exif.equivalent {
                        detail(L10n.text("image.exif.equivalent"), value: equivalent)
                    }
                    if let compensation = exif.compensation {
                        detail(L10n.text("image.exif.compensation"), value: compensation)
                    }
                    if let flash = exif.flash {
                        detail(L10n.text("image.exif.flash"), value: flash)
                    }
                }
                .font(.subheadline)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
    }

    private func detail(_ label: String, value: String) -> some View {
        LabeledContent(label, value: value)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(value)
    }
}
