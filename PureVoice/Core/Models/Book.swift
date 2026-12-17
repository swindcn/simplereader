import Foundation

struct Book: Equatable, Identifiable, Sendable {
    static func epubTitle(_ title: String) -> String {
        guard title.contains("[LucidRead ") else { return title }
        let clean = title.replacingOccurrences(
            of: #"\s+\[LucidRead (?:Compact B|Streamlined C|Refined D|AI Cover E|AI F)\]\s*$"#,
            with: "", options: .regularExpression
        )
        return clean.isEmpty ? title : clean
    }

    var id: UUID
    var title: String
    var author: String
    var format: BookFormat
    var originalFileURL: URL
    var canonicalFileURL: URL
    var coverFileURL: URL?
    var position: ReadingPosition?
    var lastOpenedAt: Date?
    var createdAt: Date
}
