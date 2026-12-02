import AppKit
import UniformTypeIdentifiers

/// What Quick AI Chat would attach from a pasteboard: local files first, otherwise raw image data. Everything else — text above all — is left for the composer to insert.
enum AIChatPasteboardContent: Sendable {
    case files([URL])
    case images([Data])

    private static let imageTypes: [NSPasteboard.PasteboardType] =
        [.png, .tiff, .init(UTType.jpeg.identifier), .init(UTType.heic.identifier)]
    private static var fileOptions: [NSPasteboard.ReadingOptionKey: Any] { [.urlReadingFileURLsOnly: true] }

    /// A paste prefers text over an image (a copy from Numbers or Word carries an image rendition beside its text); a drop prefers the image (a browser drag carries its URL as text).
    static func canAttach(_ pasteboard: NSPasteboard, imagesOverText: Bool) -> Bool {
        if pasteboard.canReadObject(forClasses: [NSURL.self], options: fileOptions) { return true }
        guard pasteboard.availableType(from: imageTypes) != nil else { return false }
        return imagesOverText || pasteboard.availableType(from: [.string]) == nil
    }

    /// Read synchronously: a drag's pasteboard is only guaranteed while the drop is being performed.
    static func read(_ pasteboard: NSPasteboard, imagesOverText: Bool) -> Self? {
        guard canAttach(pasteboard, imagesOverText: imagesOverText) else { return nil }
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: fileOptions) as? [URL],
            !urls.isEmpty {
            return .files(urls)
        }
        let images = (pasteboard.pasteboardItems ?? []).compactMap { item in
            item.availableType(from: imageTypes).flatMap { item.data(forType: $0) }
        }
        return images.isEmpty ? nil : .images(images)
    }
}
