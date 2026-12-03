import SwiftUI
import UniformTypeIdentifiers
import AICore
import KeyDockUI

struct AIImageInputView: View {
    @ObservedObject var state: AIImageDraft
    let supportsImages: Bool
    let choose: (URL) -> Void
    @State private var choosing = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button(L(state.selection == nil ? "Choose image…" : "Replace image…")) { choosing = true }
                if state.selection != nil || state.isLoading || state.needsSelectionReview { Button(L("Remove image")) { state.clear() } }
                if state.selection != nil && state.needsSelectionReview && !state.isLoading { Button(L("Keep current image")) { state.keepCurrentImage() } }
                if state.isLoading { ProgressView().controlSize(.small); Text(L("Reading image…")).font(.caption) }
                Spacer(minLength: 0)
            }.controlSize(.small)
            if let selected = state.selection {
                HStack(alignment: .top, spacing: 12) {
                    Image(decorative: selected.snapshot.thumbnail, scale: 1).resizable().scaledToFit()
                        .frame(width: 112, height: 96).padding(4).modifier(KDReadingSurface()).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(selected.snapshot.displayName).font(.callout.weight(.medium)).lineLimit(2).truncationMode(.middle)
                        Text("\(selected.snapshot.pixelWidth) × \(selected.snapshot.pixelHeight) · \(selected.snapshot.format.mimeType)")
                            .font(.caption).foregroundStyle(.secondary)
                        Text(L("Only this text and the selected image are sent. Images are not saved in task history."))
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                if !supportsImages {
                    KDInlineNotice(L("This model is not configured for image input. Review AI Service settings or remove the image."))
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if !state.isLoading {
                Text(L("Optional: one PNG or JPEG, up to 4 MiB, 32 megapixels and 32768 pixels per edge."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !state.notice.rendered().isEmpty { KDInlineNotice(state.notice.rendered()).fixedSize(horizontal: false, vertical: true) }
            else if state.needsSelectionReview && !state.isLoading {
                KDInlineNotice(L("The image selection was not completed. Remove it or choose an image again.")).fixedSize(horizontal: false, vertical: true)
            }
        }.fileImporter(isPresented: $choosing, allowedContentTypes: [.png, .jpeg], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls): if urls.count == 1, let url = urls.first { choose(url) }
            case .failure(let error): state.reportPickerFailure(error)
            }
        }
    }
}
