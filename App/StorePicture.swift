import Foundation

/// A launch that takes the store's pictures (`--store-picture`, Debug builds only). What speaks to whoever holds the device
/// stays out of them: the way to report a bug at the sidebar's foot, and the trial's pill in the Mac's titlebar.
enum StorePicture {

    static var isBeingTaken: Bool {
        #if DEBUG
        CommandLine.arguments.contains("--store-picture")
        #else
        false
        #endif
    }
}
