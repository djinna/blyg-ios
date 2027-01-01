import Foundation

/// DEBUG-only launch arguments for UI tests and simulator screenshots (ios.md: simctl can't tap).
nonisolated enum LaunchFlags {
    /// Serve the fictional blyg at https://sample.example/ instead of the network.
    static let useFixtures = "-useFixtures"
    /// Keep the library in memory: start empty, save nothing.
    static let inMemory = "-inMemoryLibrary"
    /// The saved library and its backup can't be read (DEBUG, with -inMemoryLibrary): damaged files in a temporary folder.
    static let unreadableLibrary = "-unreadableLibrary"
    /// `-seedBlyg <url>`: add this blyg at launch.
    static let seedBlyg = "-seedBlyg"
    /// `-seedFeed <url>`: also follow this plain feed at launch, after the seeded blyg (screenshots of both together).
    static let seedFeed = "-seedFeed"
    /// `-openPost <item id>`: open this post at launch, once it's loaded.
    static let openPost = "-openPost"
    /// Open the add-a-blyg sheet at launch.
    static let openAdd = "-openAdd"
    /// Open "Your blygs" at launch.
    static let openBlygs = "-openBlygs"
    /// `-connectToken <token>`: connect the seeded blyg with this token (fixtures only; never a real token).
    static let connectToken = "-connectToken"
    /// `-signIn allow|deny` (DEBUG, with `-useFixtures`): what the person does on the fixture Studio's sign-in page, which a
    /// UI test can't reach inside the system's sheet. Without it the fixture Studio offers no sign-in, as on a blyg not made with Studio.
    static let signIn = "-signIn"
    /// With -openBlyg: the connect steps start unfolded, for screenshots.
    static let startConnecting = "-startConnecting"
    /// With `-signIn allow`: the seeded blyg is signed in to at launch, for screenshots.
    static let signedIn = "-signedIn"
    /// An environment variable, not an argument: the token a live test connects a real Studio with. Only the token form's
    /// field takes it, as if pasted. Arguments show in process lists and test logs, and text typed by a UI test in its log.
    static let pastedToken = "BLYG_SANDBOX_TOKEN"
    /// `-alsoConnect <url,url>`, with -useFixtures and -inMemoryLibrary: add and connect these fixture blygs too, for a
    /// choice of where to post.
    static let alsoConnect = "-alsoConnect"
    /// `-namedRows` (DEBUG): a row of a Studio's feed is identified as `<identifier> <subscription>/<post id>`, for a live test
    /// that compares the posts on screen with the Studio's own answer.
    static let namedRows = "-namedRows"
    /// `-followReceipts <file>` (DEBUG): the id in each answer that says a Studio made a follow this app asked for goes in this
    /// file, so that a live test deletes no other.
    static let followReceipts = "-followReceipts"
    static func keepReceipt(_ id: String?) {
        guard let id, let path = value(after: followReceipts), let file = FileHandle(forWritingAtPath: path) else { return }
        file.seekToEndOfFile()
        file.write(Data("\(id)\n".utf8))
    }
    /// Open the seeded blyg's own page at launch.
    static let openBlyg = "-openBlyg"
    /// Open Settings at launch, from the feed's gear.
    static let openSettings = "-openSettings"
    /// With -openSettings: scroll to the app icon picker.
    static let showIcons = "-showIcons"
    /// With -openPost: open the reply composer for that post.
    static let openReply = "-openReply"
    /// `-quotePassage <words>`, with -openReply: the reply quotes these words from the post.
    static let quotePassage = "-quotePassage"
    /// `-seedPhotos <n>` (DEBUG), with the composer open: it starts with n generated photos, since simctl can't use the picker,
    /// scrolled to them with the keyboard down.
    static let seedPhotos = "-seedPhotos"
    /// `-seedClip <seconds>` (DEBUG), with the composer open: it starts with a generated video this long, after any seeded photos.
    static let seedClip = "-seedClip"
    /// `-undatedClip`, with -seedClip: it doesn't say when or where it was filmed.
    static let undatedClip = "-undatedClip"
    /// `-holdClip`, with -seedClip: its conversion never ends.
    static let holdClip = "-holdClip"
    /// `-clipLimit <MB>|off|none` (DEBUG, with `-useFixtures`): the clip size the fixture Studio at sample.example allows (7 without
    /// this), clips turned off, or a Studio from before clips.
    static let clipLimit = "-clipLimit"
    /// `-datedPhotos`, with -seedPhotos: the first two photos carry a date and a public spot's location,
    /// and any others nothing.
    static let datedPhotos = "-datedPhotos"
    /// `-seedTakenPhoto` (DEBUG), with the composer open: one generated photo as if from the camera.
    static let seedTakenPhoto = "-seedTakenPhoto"
    /// `-forgetStamp`: the composer starts with no remembered stamp corner or switch.
    static let forgetStamp = "-forgetStamp"
    /// `-realPlaces`, with -useFixtures: look place names up with Apple instead of answering with a sample one.
    static let realPlaces = "-realPlaces"
    /// `-stubCamera` (DEBUG), with the composer open: Take photo shows and hands over a generated shot, since a UI
    /// test can't use the system camera. The copy to Photos is the real one unless `-stubPhotoCopy` answers for it.
    static let stubCamera = "-stubCamera"
    /// `-noCamera` (DEBUG), with the composer open: Take photo is hidden, as on a device without a camera. Whether a
    /// simulator reports a camera depends on the Mac it runs on (the same iOS 27.2 simulator did on one Mac and not
    /// on another), so a UI test about the camera says which case it means.
    static let noCamera = "-noCamera"
    /// `-stubPhotoCopy saved|refused|failed` (DEBUG): every copy to Photos ends this way and nothing touches the library.
    static let stubPhotoCopy = "-stubPhotoCopy"
    /// `-noPhotoWidth` (DEBUG, with `-useFixtures`): the fixture Studio prints `{width=N%}` as text, like 0.65.0.
    static let noPhotoWidth = "-noPhotoWidth"
    /// `-readOnlyToken <origin>` (DEBUG, with `-useFixtures`): the fixture Studio at this origin answers as for a token
    /// with only the read permission. Its capabilities list no drafting or publishing, and every write answers 403.
    static let readOnlyToken = "-readOnlyToken"
    /// `-failOnePublish` (DEBUG, with `-useFixtures`): the fixture Studio at sample.example answers the first publish with an
    /// error, and refuses a second draft, so only a post that carries on with its first draft goes out.
    static let failOnePublish = "-failOnePublish"
    /// Open the composer at launch.
    static let openComposer = "-openComposer"
    /// Open the seeded blyg's list of all its posts at launch.
    static let openBlygPosts = "-openBlygPosts"
    /// `-studioFeeds manage|read` (DEBUG, with `-useFixtures`): the fixture Studio at sample.example lets its token read Studio's
    /// feeds, and with `manage` follow, unfollow and poll too; `read` answers those three 403.
    static let studioFeeds = "-studioFeeds"
    /// `-studioColors` (DEBUG, with `-useFixtures`): the fixture blygs at elsewhere.example and replies.example are Blygger
    /// Studios with colors of their own (pink, and Solarized blue), and sample.example stays another generator's.
    static let studioColors = "-studioColors"
    /// `-resetTintSetting` (DEBUG): forget a saved "Tint posts with each blyg's color", so it's on as on a first launch.
    static let resetTintSetting = "-resetTintSetting"
    /// `-feedNow <ISO 8601 date>`, with -useFixtures: the moment the main feed's window is measured from.
    static let feedNow = "-feedNow"

    /// `-addAddress <text>`, with -openAdd: type this in Add a blyg, for screenshots of its search.
    static let addAddress = "-addAddress"
    /// With -addAddress: then tap Add, for a screenshot of what a failed address offers.
    static let submitAdd = "-submitAdd"

    /// Open the sheet for adding your own blyg, to connect it.
    static let openAddMine = "-openAddMine"
    /// Bring back the feed's "Have a blyg of your own?" note, if it was put away on this simulator before.
    static let resetConnectNudge = "-resetConnectNudge"

    static func value(after flag: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    static func has(_ flag: String) -> Bool { ProcessInfo.processInfo.arguments.contains(flag) }
}
