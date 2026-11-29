import CoreText
import Foundation
import WebKit

/// The three faces in `Blyg/Fonts` (all SIL Open Font License; the license texts ship beside them).
/// SwiftUI finds them once they're registered for this process at launch. The post page's web view runs in
/// another process and can't see that, so it loads the same files through `scheme`, served from the app's
/// bundle: nothing is fetched from the network.
nonisolated enum BundledFonts {
    static let scheme = "blyglet-font"
    /// The CSS family name every bundled face takes on the post page.
    static let cssFamily = "Blyglet Prose"

    struct Face: Sendable {
        let file: String
        let italic: Bool
        /// One weight for a static face, or a range for a variable one.
        let weight: String
    }

    static func faces(for appearance: Appearance) -> [Face] {
        switch appearance {
        case .system, .studio: []
        case .plexSans: [Face(file: "IBMPlexSans.ttf", italic: false, weight: "100 700"),
                         Face(file: "IBMPlexSans-Italic.ttf", italic: true, weight: "100 700")]
        case .geist: [Face(file: "Geist.ttf", italic: false, weight: "100 900"),
                      Face(file: "Geist-Italic.ttf", italic: true, weight: "100 900")]
        case .plexSerif: [Face(file: "IBMPlexSerif-Regular.ttf", italic: false, weight: "400"),
                          Face(file: "IBMPlexSerif-Italic.ttf", italic: true, weight: "400"),
                          Face(file: "IBMPlexSerif-Bold.ttf", italic: false, weight: "700"),
                          Face(file: "IBMPlexSerif-BoldItalic.ttf", italic: true, weight: "700")]
        }
    }

    static let allFiles: Set<String> = Set(Appearance.allCases.flatMap { faces(for: $0).map(\.file) })

    /// `@font-face` rules for the post page; empty for the looks that use the phone's own fonts.
    static func fontFace(for appearance: Appearance) -> String {
        faces(for: appearance).map { face in
            "@font-face { font-family: \"\(cssFamily)\"; src: url(\"\(scheme):///\(face.file)\") format(\"truetype\"); "
                + "font-style: \(face.italic ? "italic" : "normal"); font-weight: \(face.weight); }\n"
        }.joined()
    }

    /// Once, at launch.
    static func register() {
        let urls = allFiles.compactMap { Bundle.main.url(forResource: $0, withExtension: nil) }
        CTFontManagerRegisterFontURLs(urls as CFArray, .process, true, nil)
    }
}

/// Serves the bundled font files, and only those, to the post page.
final class BundledFontSchemeHandler: NSObject, WKURLSchemeHandler {
    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        let name = task.request.url?.lastPathComponent ?? ""
        guard BundledFonts.allFiles.contains(name),
              let file = Bundle.main.url(forResource: name, withExtension: nil),
              let data = try? Data(contentsOf: file),
              let url = task.request.url,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                             headerFields: ["Content-Type": "font/ttf", "Access-Control-Allow-Origin": "*"])
        else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
}
