import FlaccyCore
import Testing

struct SystemFoldersTests {

    @Test(arguments: [
        "$RECYCLE.BIN", "System Volume Information", "#recycle", "@Recycle", "@eaDir", "#snapshot",
        "@Recently-Snapshot", "~snapshot", "lost+found",
    ])
    func binsSnapshotsAndThumbnailsAreASystemsOwnInAnyCase(name: String) {
        #expect(SystemFolders.contains(name))
    }

    @Test(arguments: ["Recycler", "Recycled", "Snapshot", "Lost + Found", "Recycle", "$", ""])
    func albumsNamedAfterABinStay(name: String) {
        #expect(!SystemFolders.contains(name))
    }
}
