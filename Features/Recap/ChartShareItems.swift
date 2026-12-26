import LinkPresentation
import MidgarCore
import UIKit
import UniformTypeIdentifiers

/// A chart card handed to the share sheet as the PNG it was drawn as, under a readable file name, with the card itself
/// as the sheet's preview, so Messages, Mail, AirDrop and Files all get the lossless picture rather than a recompressed
/// copy.
nonisolated final class ChartCardActivityItem: NSObject, UIActivityItemSource {

    private let fileURL: URL
    private let preview: UIImage
    private let title: String

    init(fileURL: URL, preview: UIImage, title: String) {
        self.fileURL = fileURL
        self.preview = preview
        self.title = title
    }

    /// Writes `png` to a fresh file under the share folder, or nothing when the disk refuses it.
    @MainActor static func write(_ png: Data, named name: String) -> URL? {
        let folder = DiskCaches.sharedFiles.url
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        do {
            try png.write(to: url, options: .atomic)
            return url
        } catch {
            MidgarLog.error("A chart card was not written for sharing: \(error.localizedDescription)", category: .ui)
            return nil
        }
    }

    func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
        fileURL
    }

    func activityViewController(_ activityViewController: UIActivityViewController, itemForActivityType activityType: UIActivity.ActivityType?) -> Any? {
        fileURL
    }

    func activityViewController(_ activityViewController: UIActivityViewController, dataTypeIdentifierForActivityType activityType: UIActivity.ActivityType?) -> String {
        UTType.png.identifier
    }

    func activityViewControllerLinkMetadata(_ activityViewController: UIActivityViewController) -> LPLinkMetadata? {
        let metadata = LPLinkMetadata()
        metadata.title = title
        metadata.originalURL = fileURL
        let provider = NSItemProvider(object: preview)
        metadata.imageProvider = provider
        metadata.iconProvider = provider
        return metadata
    }
}

/// The chart's flaccy.link page beside the card, offered only where a link can travel with a picture: a message, a
/// mail or a post. Saving to Photos, assigning to a contact or printing gets the card alone.
nonisolated final class ChartLinkActivityItem: NSObject, UIActivityItemSource {

    private let url: URL

    private static let pictureOnly: Set<UIActivity.ActivityType> = [
        .saveToCameraRoll, .assignToContact, .print, .addToReadingList, .openInIBooks, .markupAsPDF,
    ]

    init(url: URL) {
        self.url = url
    }

    func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
        url
    }

    func activityViewController(_ activityViewController: UIActivityViewController, itemForActivityType activityType: UIActivity.ActivityType?) -> Any? {
        guard let activityType else { return url }
        if Self.pictureOnly.contains(activityType) { return nil }
        if activityType.rawValue.localizedCaseInsensitiveContains("instagram") { return nil }
        return url
    }
}
