import Foundation

/// A launch that takes the store's pictures (`--store-picture`, Debug builds only). Its window leaves out what speaks to
/// whoever sits at the Mac: the trial's pill in the titlebar and the way to report a bug at the sidebar's foot.
enum StorePicture {

    static var isBeingTaken: Bool {
        #if DEBUG
        CommandLine.arguments.contains("--store-picture")
        #else
        false
        #endif
    }
}
