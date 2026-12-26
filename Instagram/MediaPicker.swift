import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// A photo or video picked for a new post.
struct PickedMedia {
    let data: Data
    let name: String
    let mime: String
}

enum PickResult {
    case picked(PickedMedia)
    case cancelled
    case failed
}

/// The iPhone's own photo picker. Kept only sees the one item you pick.
/// Photos are re-saved as JPEG, which also removes location data.
struct MediaPicker: UIViewControllerRepresentable {
    let onFinish: (PickResult) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .any(of: [.images, .videos])
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onFinish: (PickResult) -> Void
        init(onFinish: @escaping (PickResult) -> Void) { self.onFinish = onFinish }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            guard let provider = results.first?.itemProvider else { finish(.cancelled); return }

            if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
                provider.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { url, _ in
                    // The file is deleted when this returns, so read it now.
                    guard let url, let data = try? Data(contentsOf: url) else { self.finish(.failed); return }
                    let mp4 = url.pathExtension.lowercased() == "mp4"
                    self.finish(.picked(PickedMedia(data: data,
                                                    name: mp4 ? "video.mp4" : "video.mov",
                                                    mime: mp4 ? "video/mp4" : "video/quicktime")))
                }
            } else if provider.canLoadObject(ofClass: UIImage.self) {
                provider.loadObject(ofClass: UIImage.self) { object, _ in
                    guard let jpeg = (object as? UIImage)?.jpegData(compressionQuality: 0.9) else {
                        self.finish(.failed); return
                    }
                    self.finish(.picked(PickedMedia(data: jpeg, name: "photo.jpg", mime: "image/jpeg")))
                }
            } else {
                finish(.failed)
            }
        }

        private func finish(_ result: PickResult) {
            DispatchQueue.main.async { self.onFinish(result) }
        }
    }
}
