import FlaccyCore
import FlaccyEngine
import MidgarCore
import UIKit

/// What stands behind Now Playing for the song in hand, and every change a person makes to it.
///
/// A picture picked online shows at once as its small copy, while the large one loads and is then kept in the library. The
/// load belongs to this object and not to the sheet, so closing the sheet does not lose the pick.
final class PlayerBackdropStore {

    /// What the player draws behind itself.
    enum Scene {
        case automatic
        case colors
        case picture(UIImage, BackdropLook)
    }

    struct Worn {
        let choice: BackdropChoice?
        let scene: Scene
        let brightness: Double

        static let automatic = Worn(choice: nil, scene: .automatic, brightness: 0)
    }

    static let shared = PlayerBackdropStore()
    static let didChange = Notification.Name("PlayerBackdropDidChange")
    /// The object is the `BackdropLook` the strength slider asks for right now.
    static let didChangeLook = Notification.Name("PlayerBackdropDidChangeLook")
    /// The object is the sentence that says what went wrong.
    static let didFail = Notification.Name("PlayerBackdropDidFail")

    /// A picture ready to draw, with its mean light from 0 to 1.
    private final class Decoded: Sendable {
        let image: UIImage
        let brightness: Double

        nonisolated init(_ image: UIImage) {
            self.image = image
            brightness = PlayerBackdropStore.brightness(of: image)
        }
    }

    private struct Arriving {
        var choice: BackdropChoice
        let subject: BackdropSubject
        let preview: Decoded
        /// The large picture is here and being written down.
        var isLanding = false
        let id = UUID()
    }

    private nonisolated static let longestSide: CGFloat = 2048
    private nonisolated static let quality: CGFloat = 0.82

    private let database: DatabaseManager
    private let client = BackdropPictureClient()
    private let decoded = NSCache<NSString, Decoded>()
    private var arriving: Arriving?
    private var arrival: Task<Void, Never>?
    private var writing: Task<Void, Never>?

    init(database: DatabaseManager = .shared) {
        self.database = database
        decoded.countLimit = 3
    }

    func worn(for subject: BackdropSubject) async -> Worn {
        if let arriving, let key = subject.key(arriving.choice.scope), key == arriving.subject.key(arriving.choice.scope) {
            return Self.worn(arriving.preview, as: arriving.choice)
        }
        await writing?.value
        let database = database
        guard let choice = await Task.detached(priority: .userInitiated, operation: {
            try? database.playerBackdrop(for: subject)
        }).value else { return .automatic }
        switch choice.kind {
        case .automatic: return Worn(choice: choice, scene: .automatic, brightness: 0)
        case .colors: return Worn(choice: choice, scene: .colors, brightness: 0)
        case .picture:
            guard let picture = await picture(choice.scope, of: subject) else { return .automatic }
            return Self.worn(picture, as: choice)
        }
    }

    private static func worn(_ picture: Decoded, as choice: BackdropChoice) -> Worn {
        let look = BackdropLook.picked(strength: choice.strength, brightness: picture.brightness)
        return Worn(choice: choice, scene: .picture(picture.image, look), brightness: picture.brightness)
    }

    private func picture(_ scope: BackdropScope, of subject: BackdropSubject) async -> Decoded? {
        guard let key = subject.key(scope) else { return nil }
        let place = "\(scope.rawValue)\0\(key)" as NSString
        if let kept = decoded.object(forKey: place) { return kept }
        let database = database
        let read = await Task.detached(priority: .userInitiated) { () -> Decoded? in
            guard let data = try? database.playerBackdropPicture(scope, of: subject) else { return nil }
            return AlbumArtworkCache.decode(data, maxPixelSize: Self.longestSide).map(Decoded.init)
        }.value
        if let read { decoded.setObject(read, forKey: place) }
        return read
    }

    /// Puts a picture found online behind `subject`, first as the `thumbnail` its tile shows.
    func pick(_ picture: BackdropPicture, thumbnail: UIImage, scope: BackdropScope, strength: Int, of subject: BackdropSubject) {
        let choice = BackdropChoice(
            scope: scope, kind: .picture, strength: strength, credit: picture.credit, page: picture.page
        )
        let client = client
        expect(choice, preview: thumbnail, of: subject, failure: PlayerBackdropCopy.notLoaded) {
            try? await client.data(from: picture.full)
        }
    }

    /// Puts a picture of the person's own behind `subject`.
    func use(_ data: Data, scope: BackdropScope, strength: Int, of subject: BackdropSubject) async {
        let preview = await Task.detached(priority: .userInitiated) {
            AlbumArtworkCache.decode(data, maxPixelSize: 600)
        }.value
        guard let preview else { return fail(PlayerBackdropCopy.unreadable) }
        let choice = BackdropChoice(scope: scope, kind: .picture, strength: strength)
        expect(choice, preview: preview, of: subject, failure: PlayerBackdropCopy.unreadable) { data }
    }

    private func expect(
        _ choice: BackdropChoice, preview: UIImage, of subject: BackdropSubject, failure: String,
        load: @escaping @Sendable () async -> Data?
    ) {
        arrival?.cancel()
        let pending = Arriving(choice: choice, subject: subject, preview: Decoded(preview))
        arriving = pending
        announce()
        arrival = Task { [weak self] in
            let data = await load()
            let picture = await Task.detached(priority: .userInitiated) {
                data.flatMap { AlbumArtworkCache.decode($0, maxPixelSize: Self.longestSide) }?
                    .jpegData(compressionQuality: Self.quality)
            }.value
            guard let self, !Task.isCancelled, let arrived = arriving, arrived.id == pending.id else { return }
            guard let picture else {
                arriving = nil
                announce()
                return fail(failure)
            }
            arriving?.isLanding = true
            write(landing: arrived.id) { try $0.savePlayerBackdrop(arrived.choice, picture: picture, of: subject) }
        }
    }

    func useColors(scope: BackdropScope, of subject: BackdropSubject) {
        letGo()
        write { try $0.savePlayerBackdrop(BackdropChoice(scope: scope, kind: .colors), picture: nil, of: subject) }
    }

    func useAutomatic(scope: BackdropScope, of subject: BackdropSubject) {
        letGo()
        write { try $0.resetPlayerBackdrop(scope, of: subject) }
    }

    /// Shows the background for `new` instead of `old`, and for nothing it showed for before.
    func move(from old: BackdropScope, to new: BackdropScope, of subject: BackdropSubject) {
        if let current = arriving, current.subject == subject, current.choice.scope == old {
            arriving?.choice.scope = new
            guard current.isLanding else { return announce() }
        }
        write { try $0.movePlayerBackdrop(from: old, to: new, of: subject) }
    }

    /// Follows the slider on screen; `saves` once the finger lifts.
    func setStrength(_ strength: Int, of worn: Worn, for subject: BackdropSubject, saves: Bool) {
        guard let choice = worn.choice else { return }
        let look = BackdropLook.picked(strength: strength, brightness: worn.brightness)
        NotificationCenter.default.post(name: Self.didChangeLook, object: look)
        guard saves else { return }
        if let current = arriving, current.subject == subject {
            arriving?.choice.strength = strength
            guard current.isLanding else { return }
        }
        write { try $0.setPlayerBackdropStrength(strength, choice.scope, of: subject) }
    }

    private func letGo() {
        arrival?.cancel()
        arriving = nil
    }

    /// Changes the library one step after another, off the main thread, and tells the player once it is done. A pick that has
    /// arrived, `landing`, is let go in the same moment, so its small copy never gives way to what stood there before.
    private func write(landing: UUID? = nil, _ change: @escaping @Sendable (DatabaseManager) throws -> Void) {
        let earlier = writing
        let database = database
        writing = Task { [weak self] in
            await earlier?.value
            let failure = await Task.detached(priority: .userInitiated) { () -> String? in
                do { try change(database) } catch { return error.localizedDescription }
                return nil
            }.value
            guard let self else { return }
            decoded.removeAllObjects()
            if let landing, arriving?.id == landing { arriving = nil }
            if let failure {
                MidgarLog.error("Player background not saved: \(failure)", category: .database)
                fail(PlayerBackdropCopy.notSaved)
            }
            announce()
        }
    }

    private func announce() {
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    private func fail(_ message: String) {
        NotificationCenter.default.post(name: Self.didFail, object: message)
    }

    /// The mean light of a picture, read from a copy of 16 by 16.
    nonisolated static func brightness(of image: UIImage) -> Double {
        let side = 16
        var pixels = [UInt8](repeating: 0, count: side * side)
        let isDrawn = pixels.withUnsafeMutableBytes { buffer in
            guard let cgImage = image.cgImage, let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard isDrawn else { return 1 }
        return Double(pixels.reduce(0) { $0 + Int($1) }) / Double(pixels.count * 255)
    }
}
