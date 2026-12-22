import Foundation

/// The words of the welcome and of its Flaccy Server step.
nonisolated enum WelcomeCopy {

    static var title: String { String(localized: "Welcome to Flaccy") }
    static var subtitle: String { String(localized: "The player for the music you own.") }
    static var question: String { String(localized: "Where is your music?") }

    static var computerTitle: String { String(localized: "On my computer") }
    static var computerDetail: String {
        String(localized: "Send it over Wi-Fi from the computer's web browser, or stream all of it with Flaccy Server. Both are free to set up.")
    }
    static var filesTitle: String { (DeviceKind.isPad ? String(localized: "On this iPad or in Files") : String(localized: "On this iPhone or in Files")) }
    static var filesDetail: String { String(localized: "Add songs and folders from Files, iCloud Drive or a USB drive.") }
    static var serverTitle: String { String(localized: "On a music server") }
    static var serverDetail: String { String(localized: "Connect Navidrome, Jellyfin (with its Subfin plugin) or another Subsonic server.") }

    static var sample: String { String(localized: "Just looking? Play the free sample album") }
    static var notNow: String { String(localized: "Not Now") }

    static var pitchTitle: String { String(localized: "Your whole library, everywhere") }
    static var pitchLead: String {
        (DeviceKind.isPad ? String(localized: "Flaccy Server runs on the computer your music lives on and plays all of it on this iPad, at home or away.") : String(localized: "Flaccy Server runs on the computer your music lives on and plays all of it on this iPhone, at home or away."))
    }
    static var pitchSpaceTitle: String { String(localized: "Every song, none of the space") }
    static var pitchSpaceDetail: String {
        (DeviceKind.isPad ? String(localized: "Play your whole collection without copying a file to this iPad.") : String(localized: "Play your whole collection without copying a file to this iPhone."))
    }
    static var pitchLookupsTitle: String { String(localized: "Looked up once, for every device") }
    static var pitchLookupsDetail: String {
        String(localized: "Covers, lyrics, years and genres are found on the server and reach every Flaccy you use.")
    }
    static var pitchSyncTitle: String { String(localized: "Everything in step") }
    static var pitchSyncDetail: String {
        String(localized: "Playlists, loves, plays and song volumes match on every device.")
    }
    static var pitchFreeTitle: String { String(localized: "Free, open source and private") }
    static var pitchFreeDetail: String {
        String(localized: "Flaccy Server costs nothing, and your music stays on your own devices.")
    }
    static var howTitle: String { String(localized: "How to set it up") }
    static var awayTitle: String { String(localized: "Away from home?") }
    static var awayDetail: String {
        (DeviceKind.isPad ? String(localized: "Install Tailscale on this iPad and on your computer, signed in to the same account, and your music plays anywhere.") : String(localized: "Install Tailscale on this iPhone and on your computer, signed in to the same account, and your music plays anywhere."))
    }
    static var getTailscale: String { String(localized: "Get Tailscale") }
    static var stepServerTitle: String { String(localized: "Start Flaccy Server") }
    static var sendGuide: String { String(localized: "Send the Setup Guide to My Computer") }
    static var sendGuideMessage: String { String(localized: "Set up Flaccy Server on this computer") }
    static var stepScanTitle: String { String(localized: "Scan the code") }
    static var stepScanDetail: String {
        (DeviceKind.isPad ? String(localized: "Keep this iPad on the same Wi-Fi. When your computer shows a code, scan it and Flaccy connects.") : String(localized: "Keep this iPhone on the same Wi-Fi. When your computer shows a code, scan it and Flaccy connects."))
    }
    static var scan: String { String(localized: "Scan the Code") }
    static var typeInstead: String { String(localized: "Type the Address Instead") }
    static var proNote: String {
        String(localized: "Flaccy Server is free on your computer. Listening here and keeping everything in step are part of Flaccy Pro.")
    }

    /// The public setup guide, the one link a person can open on the computer itself.
    static let setupGuideURL = URL(string: "https://midgarcorp.cc/flaccy/server")!
}
