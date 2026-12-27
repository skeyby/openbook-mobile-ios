import SwiftUI
import OpenBookCore

/// Posts and comments share the same image viewer and inline video player.
struct PostAttachmentsView: View {
    let attachments: [Media]
    @Binding var selection: PostImageSelection?
    var body: some View {
        ForEach(attachments) { media in
            if media.mediaMimeType.hasPrefix("image/"),
               let imageURL = safeImageURL(media.mediaUrl) ?? safeImageURL(media.mediaPreviewUrl) {
                Button {
                    selection = PostImageSelection(id: media.id, url: imageURL,
                                                     description: media.mediaAltText ?? L10n.text("image.attached"),
                                                     exif: media.mediaExif)
                } label: {
                    if let preview = safeImageURL(media.mediaPreviewUrl) {
                        AsyncImage(url: preview) { phase in
                            switch phase {
                            case .success(let image):
                                image.resizable().allowedDynamicRange(.constrainedHigh)
                                    .scaledToFit()
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                            case .failure: Label(L10n.text("image.open"), systemImage: "photo")
                            default: ProgressView().frame(height: 100)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: 360)
                    } else {
                        Label(L10n.text("image.open"), systemImage: "photo")
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.text("image.openNamed", media.mediaAltText ?? L10n.text("image.attached")))
                .accessibilityHint(L10n.text("image.fullHint"))
            } else if media.mediaMimeType.hasPrefix("video/"), let url = safeImageURL(media.mediaUrl) {
                PostVideoView(media: media, url: url).id(media.id + url.absoluteString)
            } else if let url = safeImageURL(media.mediaUrl) {
                Link(destination: url) {
                    Label(media.mediaAltText ?? L10n.text("attachment.open"), systemImage: media.mediaMimeType.hasPrefix("video/") ? "video" : "paperclip")
                }
            }
        }
    }
}
