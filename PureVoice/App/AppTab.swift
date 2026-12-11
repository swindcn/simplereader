enum AppTab: CaseIterable {
    case library
    case bookstore
    case importBooks
    case settings

    var title: String {
        title(in: AppStrings(language: .chinese))
    }

    func title(in strings: AppStrings) -> String {
        switch self {
        case .library:
            return strings.libraryTab
        case .bookstore:
            return strings.language == .chinese ? "书城" : "Bookstore"
        case .importBooks:
            return strings.importTab
        case .settings:
            return strings.settingsTab
        }
    }

    var systemImage: String {
        switch self {
        case .library:
            return "books.vertical"
        case .bookstore:
            return "book.closed"
        case .importBooks:
            return "square.and.arrow.down"
        case .settings:
            return "gearshape"
        }
    }
}
