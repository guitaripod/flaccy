import AudioToolbox
import AVFoundation
import FlaccyCore
import MidgarCore

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

extension AudioPlayer {

    /// Songs of a run fail faster than anyone could read, so the word waits until none has failed for this long and
    /// then speaks for all of them.
    private static let failureNoticeDelay: Duration = .milliseconds(600)

    func songCouldNotPlay(_ track: Track, inARow count: Int, error: (any Error)?) {
        failureNotice?.cancel()
        failureNotice = Task { [weak self] in
            try? await Task.sleep(for: Self.failureNoticeDelay)
            guard !Task.isCancelled, let self else { return }
            let failure = await self.failure(of: track, error: error)
            guard !Task.isCancelled else { return }
            MidgarLog.failure(
                .playback, failure.faultCode, "\(count) in a row could not play, the last at index \(self.currentIndex)", category: .playback
            )
            await self.explain(PlaybackFailureCopy.message(title: track.title, count: count, failure: failure))
        }
    }

    /// Tells a file that is gone from one that cannot be decoded. The file is looked for off the main thread, since a
    /// network drive that went away can take its time to say so.
    private func failure(of track: Track, error: (any Error)?) async -> PlaybackFailure {
        if track.remoteSong != nil {
            return isWholeOnDevice(track) || PlaybackFailure.isInTheMusic(error) ? .unreadable : .unsent
        }
        let path = track.fileURL.path
        let isThere = await Task.detached { FileManager.default.fileExists(atPath: path) }.value
        return isThere ? .unreadable : .missing
    }

    /// Shows why the music moved on, or once the app is next in front, why it stopped. Music that found its way by then
    /// needs no explaining.
    private func explain(_ message: String) async {
        if Self.frontWindow == nil {
            await Self.appComesForward()
            guard !isPlaying else { return }
        }
        guard !Task.isCancelled, let window = Self.frontWindow else { return }
        #if os(tvOS)
        TVRouter.shared.toast(TVServerKeeper.shared.removedFrom.map(TVServerCopy.removedTitle) ?? message, style: .error)
        #elseif canImport(UIKit)
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        ToastView.show(message, in: window, style: .error)
        #else
        MacToast.show(message, style: .error, in: window)
        #endif
    }

    #if canImport(UIKit)
    /// The window the person is looking at, which a toast goes on to stand above any sheet.
    static var frontWindow: UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?
            .keyWindow
    }

    private static let comesForward = UIApplication.didBecomeActiveNotification
    #else
    static var frontWindow: NSWindow? { NSApp.keyWindow ?? NSApp.mainWindow }

    private static let comesForward = NSApplication.didBecomeActiveNotification
    #endif

    private static func appComesForward() async {
        for await _ in NotificationCenter.default.notifications(named: comesForward).map({ _ in }) { break }
        try? await Task.sleep(for: .milliseconds(500))
    }
}

extension PlaybackFailure {

    /// What AVFoundation answers once it has a song's bytes and cannot make music of them.
    private static let undecodable: Set<AVError.Code> = [
        .decodeFailed, .decoderNotFound, .failedToLoadMediaData, .fileFailedToParse, .fileFormatNotRecognized,
        .formatUnsupported, .incompatibleAsset, .invalidSourceMedia, .noSourceTrack, .operationNotSupportedForAsset,
        .undecodableMediaData,
    ]

    /// What the audio toolbox says of such bytes where AVFoundation calls the failure unknown. Running out of memory is
    /// how it puts a FLAC with a hole in it.
    private static let undecodableStatuses: Set<OSStatus> = [
        kAudioFileUnsupportedFileTypeError, kAudioFileUnsupportedDataFormatError, kAudioFileInvalidChunkError,
        kAudioFileInvalidPacketOffsetError, kAudioFileInvalidFileError, kAudioCodecBadDataError,
        kAudioCodecUnsupportedFormatError, kAudio_MemFullError,
    ]

    /// Whether `error` says that the music itself is at fault, rather than whatever should have brought it: a connection
    /// that failed arrives as an error of the URL loading system, or as an unknown one without a status of the toolbox.
    static func isInTheMusic(_ error: (any Error)?) -> Bool {
        guard let error = error as? AVError else { return false }
        guard error.code == .unknown else { return undecodable.contains(error.code) }
        guard let cause = error.userInfo[NSUnderlyingErrorKey] as? NSError, cause.domain == NSOSStatusErrorDomain else { return false }
        return undecodableStatuses.contains(OSStatus(clamping: cause.code))
    }

    fileprivate var faultCode: MidgarSignal.FaultCode {
        switch self {
        case .missing: .notFound
        case .unreadable: .corrupt
        case .unsent: .server
        }
    }
}
