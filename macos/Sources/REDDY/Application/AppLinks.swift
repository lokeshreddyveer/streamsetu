import Foundation

/// Where people go for help and information. Every in-app link to the website and the contact address come from here, so a change is made once.
enum AppLinks {
    private static func page(_ path: String) -> URL { URL(string: "https://reddyapps.app/apps/streamsetu" + path)! }
    static let home = page("")
    static let support = page("/support")
    static let privacy = page("/privacy")
    static let guide = page("/guide")
    static let releaseNotes = page("/release-notes")
    static let contactEmail = LegalText.contactEmail
    static let copyright = "© 2026 Reddy Apps"
    /// A new mail to the contact address about a security problem.
    static var securityReport: URL { URL(string: "mailto:\(contactEmail)?subject=StreamSetu%20security%20report")! }
}
