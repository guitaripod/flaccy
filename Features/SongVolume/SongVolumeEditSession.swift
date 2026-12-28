import FlaccyCore
import FlaccyEngine
import Foundation

/// One song's or album's level while a control moves: the sound follows every step at
/// once and the level is saved when the control rests, so a drag across the
/// slider writes once instead of on every step.
@MainActor
final class SongVolumeEditSession {

    private static let saveDelay: Duration = .milliseconds(350)

    private(set) var subject: SongVolumeSubject
    private(set) var level: Int
    private var pendingSave: Task<Void, Never>?
    private let onSaveFailure: (String) -> Void

    init(subject: SongVolumeSubject, onSaveFailure: @escaping (String) -> Void) {
        self.subject = subject
        self.level = subject.storedLevel
        self.onSaveFailure = onSaveFailure
    }

    /// Saves what the last subject was moved to and turns to `subject`.
    func turn(to subject: SongVolumeSubject) {
        save()
        self.subject = subject
        level = subject.storedLevel
    }

    /// Moves to `tenths`, heard at once and saved shortly after. Answers false when the level did not change.
    @discardableResult
    func move(to tenths: Int) -> Bool {
        let clamped = SongGain.clamped(tenths)
        guard clamped != level else { return false }
        level = clamped
        subject.preview(clamped)
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: Self.saveDelay)
            guard !Task.isCancelled else { return }
            self?.save()
        }
        return true
    }

    /// Saves now, for when the control is let go or the screen closes.
    func save() {
        pendingSave?.cancel()
        pendingSave = nil
        guard subject.storedLevel != level else { return }
        do {
            level = try subject.save(level)
        } catch {
            level = subject.storedLevel
            onSaveFailure(subject.saveFailure)
        }
    }
}
