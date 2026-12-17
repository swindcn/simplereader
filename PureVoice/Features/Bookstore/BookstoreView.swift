import SwiftUI

struct BookstoreView: View {
    @Environment(\.appStrings) private var strings
    @Environment(\.appFontSize) private var appFontSize
    @ObservedObject var model: BookstoreViewModel
    @ObservedObject private var downloads: CatalogDownloadCoordinator
    @State private var selected: CatalogBook?
    @State private var pendingRead: Book?
    @State private var pendingListen: Book?
    @State private var pendingSubscription = false
    let onRead: (Book) -> Void
    let onListen: (Book) -> Void
    let onSubscribe: () -> Void
    private var chinese: Bool { strings.language == .chinese }

    init(model: BookstoreViewModel, onRead: @escaping (Book) -> Void, onListen: @escaping (Book) -> Void,
         onSubscribe: @escaping () -> Void) {
        self.model = model; self.downloads = model.downloads
        self.onRead = onRead; self.onListen = onListen; self.onSubscribe = onSubscribe
    }
    var body: some View {
        NavigationView {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    if model.loadFailed {
                        HStack {
                            Text(chinese ? "无法更新书城" : "Could not refresh bookstore")
                            Spacer()
                            Button { Task { await model.load() } } label: { Image(systemName: "arrow.clockwise") }
                                .accessibilityLabel(chinese ? "重试" : "Retry")
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .font(.callout)
                    }
                    if !model.query.isEmpty {
                        catalogGrid(model.filteredBooks)
                    } else if let document = model.document {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(chinese ? "分类" : "Browse Categories").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 10) {
                              ForEach(document.categories) { category in
                                NavigationLink {
                                    BookstoreCategoryView(model: model, category: category, selection: $selected)
                                } label: {
                                    VStack(spacing: 8) {
                                        Image(systemName: category.systemImage)
                                            .font(.system(size: 26, weight: .regular))
                                            .frame(height: 30).foregroundStyle(DesignTokens.primary)
                                        Text("Ag\nAg").hidden()
                                            .frame(maxWidth: .infinity)
                                            .overlay(alignment: .top) {
                                                Text(chinese ? category.nameZh : category.nameEn)
                                                    .lineLimit(2).truncationMode(.tail)
                                            }
                                            .font(.caption.weight(.medium))
                                            .multilineTextAlignment(.center)
                                            .frame(maxWidth: .infinity)
                                    }
                                    .padding(.vertical, 12).padding(.horizontal, 4)
                                    .frame(maxWidth: .infinity)
                                    .background(DesignTokens.fieldBackground, in: RoundedRectangle(cornerRadius: 8))
                                    .foregroundStyle(DesignTokens.onSurface)
                                }
                                .buttonStyle(.plain)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(chinese ? category.nameZh : category.nameEn)
                                .accessibilityIdentifier("bookstore.category.\(category.id)")
                              }
                            }
                        }
                        HStack {
                            Text(chinese ? "编辑精选" : "Editor's Picks").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                            Spacer()
                            NavigationLink(chinese ? "全部" : "See All") {
                                BookstoreCategoryView(model: model, category: nil, selection: $selected)
                            }
                        }
                        catalogGrid(model.featuredBooks)
                    } else if model.loading { ProgressView().frame(maxWidth: .infinity, minHeight: 180) }
                    if !model.loading && model.document != nil && model.visibleBooks.isEmpty {
                        Text(chinese ? "暂无可用书籍" : "No books available").foregroundStyle(DesignTokens.onSurfaceVariant)
                    }
                }
                .padding(DesignTokens.edgeMargin)
            }
            .background(DesignTokens.background.ignoresSafeArea())
            .navigationTitle(chinese ? "书城" : "Bookstore")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $model.query, prompt: chinese ? "书名或作者" : "Title or author")
            .refreshable { await model.load() }
        }
        .navigationViewStyle(.stack)
        .task { await model.load() }
        .fullScreenCover(item: $selected, onDismiss: {
            if pendingSubscription { pendingSubscription = false; onSubscribe() }
            else if let book = pendingRead { pendingRead = nil; onRead(book) }
            else if let book = pendingListen { pendingListen = nil; onListen(book) }
        }) { book in
            CatalogBookDetailView(model: model, book: book, onRead: {
                pendingRead = $0; selected = nil
            }, onListen: {
                pendingListen = $0; selected = nil
            })
            .appFontSize(appFontSize)
            .appLanguage(strings.language)
        }
        .onChange(of: downloads.error) { error in
            if error == .subscriptionRequired {
                downloads.dismissError()
                if selected != nil { pendingSubscription = true; selected = nil }
                else { onSubscribe() }
            }
        }
        .alert(chinese ? "下载提示" : "Download Notice", isPresented: Binding(
            get: { selected == nil && downloads.error != nil && downloads.error != .subscriptionRequired },
            set: { if !$0 { downloads.dismissError() } })) {
                Button(strings.ok, role: .cancel) { downloads.dismissError() }
            } message: {
                Text(chinese ? "下载未完成。请检查网络或可用空间后重试。" : "The download could not be completed. Check your connection and available storage, then try again.")
            }
    }
    private func catalogGrid(_ books: [CatalogBook]) -> some View {
        BookstoreGrid(model: model, books: books, selection: $selected)
    }
}

private struct BookstoreCategoryView: View {
    @Environment(\.appStrings) private var strings
    @ObservedObject var model: BookstoreViewModel
    @ObservedObject private var downloads: CatalogDownloadCoordinator
    let category: CatalogCategory?
    @Binding var selection: CatalogBook?
    @State private var query = ""
    init(model: BookstoreViewModel, category: CatalogCategory?, selection: Binding<CatalogBook?>) {
        self.model = model; self.downloads = model.downloads; self.category = category; self._selection = selection
    }
    var body: some View {
        ScrollView {
            BookstoreGrid(model: model,
                books: CatalogBrowsing.filter(model.visibleBooks, category: category?.id, query: query), selection: $selection)
                .padding(DesignTokens.edgeMargin)
        }
        .background(DesignTokens.background.ignoresSafeArea())
        .navigationTitle(category.map { strings.language == .chinese ? $0.nameZh : $0.nameEn } ?? (strings.language == .chinese ? "全部书籍" : "All Books"))
        .searchable(text: $query, prompt: strings.language == .chinese ? "书名或作者" : "Title or author")
    }
}

private struct BookstoreGrid: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    private var columns: [GridItem] {
        if horizontalSizeClass == .regular {
            return [GridItem(.adaptive(minimum: 148), spacing: 18, alignment: .top)]
        }
        return Array(repeating: GridItem(.flexible(), spacing: 18, alignment: .top), count: 2)
    }
    @Environment(\.appStrings) private var strings
    @ObservedObject var model: BookstoreViewModel
    let books: [CatalogBook]
    @Binding var selection: CatalogBook?
    var body: some View {
        Group {
            if books.isEmpty { Text(strings.language == .chinese ? "未找到书籍" : "No books found").foregroundStyle(DesignTokens.onSurfaceVariant) }
            LazyVGrid(columns: columns, alignment: .leading, spacing: 24) {
                ForEach(books) { book in
                    Button { selection = book } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            CatalogBookCover(url: model.coverURL(for: book, thumbnail: true), title: book.title)
                                .aspectRatio(2 / 3, contentMode: .fit)
                                .overlay(alignment: .bottomTrailing) {
                                    if let local = model.localBooks[book.id],
                                       let value = BookProgressSummary(position: local.position).coverPercentage {
                                        Text("100%").hidden()
                                            .overlay { Text(value) }
                                            .font(.caption.weight(.semibold)).monospacedDigit()
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 7).padding(.vertical, 4)
                                            .background(Color.black.opacity(0.2),
                                                in: RoundedRectangle(cornerRadius: 6))
                                            .padding(8)
                                            .accessibilityHidden(true)
                                    }
                                }
                            Text("Ag\nAg").hidden()
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .overlay(alignment: .topLeading) { Text(book.title).lineLimit(2).truncationMode(.tail) }
                                .font(.headline).foregroundStyle(DesignTokens.onSurface)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text("Ag").hidden()
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .overlay(alignment: .leading) { Text(book.authors.joined(separator: ", ")).lineLimit(1).truncationMode(.tail) }
                                .font(.subheadline).foregroundStyle(DesignTokens.onSurfaceVariant)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if model.localBooks[book.id] == nil, let task = model.task(for: book) {
                                Text(task.statusLabel(chinese: strings.language == .chinese)).font(.caption).foregroundStyle(DesignTokens.primary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(accessibilityLabel(book))
                    .accessibilityIdentifier("bookstore.book.\(book.id)")
                }
            }
        }
    }
    private func accessibilityLabel(_ book: CatalogBook) -> String {
        let state = model.localBooks[book.id].map {
            (strings.language == .chinese ? "已加入书架，" : "In Library, ") + BookProgressSummary(position: $0.position).label(chinese: strings.language == .chinese)
        } ?? model.task(for: book)?.statusLabel(chinese: strings.language == .chinese) ?? ""
        return ([book.title, book.authors.joined(separator: ", "), state]).filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

private struct CatalogBookDetailView: View {
    @Environment(\.appStrings) private var strings
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: BookstoreViewModel
    @ObservedObject private var downloads: CatalogDownloadCoordinator
    let book: CatalogBook
    let onRead: (Book) -> Void
    let onListen: (Book) -> Void
    @State private var addFailed = false
    private var chinese: Bool { strings.language == .chinese }
    init(model: BookstoreViewModel, book: CatalogBook, onRead: @escaping (Book) -> Void, onListen: @escaping (Book) -> Void) {
        self.model = model; self.downloads = model.downloads; self.book = book
        self.onRead = onRead; self.onListen = onListen
    }
    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    HStack(alignment: .top, spacing: 18) {
                        CatalogBookCover(url: model.coverURL(for: book), title: book.title,
                            thumbnailURL: model.coverURL(for: book, thumbnail: true))
                            .frame(width: 110, height: 165).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 10) {
                            Text(book.title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                                .accessibilityIdentifier("bookstore.detail.title")
                            Text(book.authors.joined(separator: ", ")).font(.body)
                            if !book.translators.isEmpty {
                                Text((chinese ? "译者：" : "Translated by ") + book.translators.joined(separator: ", ")).font(.subheadline)
                            }
                            if let category = model.document?.categories.first(where: { $0.id == book.categoryID }) {
                                Text(chinese ? category.nameZh : category.nameEn).font(.subheadline).foregroundStyle(DesignTokens.onSurfaceVariant)
                            }
                            Text("\(book.languages.joined(separator: ", ")) · EPUB").font(.subheadline)
                            HStack(spacing: 8) {
                                Text(ByteCountFormatter.string(fromByteCount: book.assets.epub.bytes, countStyle: .file))
                                Text("·").accessibilityHidden(true)
                                Text(chinese ? "\(book.wordCount.formatted()) 词" : "\(book.wordCount.formatted()) words")
                            }
                            .font(.caption).lineLimit(1).minimumScaleFactor(0.75)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Divider().accessibilityHidden(true)
                    if !book.subjects.isEmpty {
                        Text(book.subjects.joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(DesignTokens.onSurfaceVariant)
                    }
                    Text(chinese ? "内容简介" : "About This Book").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    ForEach(Array(book.descriptionParagraphs.enumerated()), id: \.offset) { _, paragraph in
                        Text(paragraph).font(.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            .accessibilityElement(children: .ignore).accessibilityLabel(paragraph)
                    }
                    Divider().accessibilityHidden(true)
                    Text(chinese ? "来源与许可" : "Source & License").font(.headline).accessibilityAddTraits(.isHeader)
                    Link(chinese ? "查看原版来源" : "Original source", destination: book.rights.sourceURL)
                    Text(book.rights.license).font(.footnote)
                    Text(book.rights.adaptationNotice).font(.footnote)
                    if let statement = book.rights.statement { Text(statement).font(.footnote) }
                    Text(chinese ? "此版本按美国公版范围提供。阅读与听书适用应用试用和订阅规则。" : "This edition is offered for the United States. Reading and listening are subject to the app's trial and subscription terms.")
                        .font(.footnote).foregroundStyle(DesignTokens.onSurfaceVariant)
                }
                .padding(DesignTokens.edgeMargin)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(DesignTokens.background.ignoresSafeArea())
            .foregroundStyle(DesignTokens.onSurface)
            .navigationTitle(chinese ? "书籍详情" : "Book Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .navigationBarLeading) {
                Button { dismiss() } label: { Image(systemName: "chevron.left").frame(minWidth: 44, minHeight: 44) }
                    .accessibilityLabel(chinese ? "返回书城" : "Back to Bookstore")
            } }
            .safeAreaInset(edge: .bottom, spacing: 0) { actions.padding().background(DesignTokens.surfaceElevated) }
        }
        .navigationViewStyle(.stack)
        .alert(chinese ? "下载提示" : "Download Notice", isPresented: Binding(
            get: { addFailed || (downloads.error != nil && downloads.error != .subscriptionRequired) },
            set: { if !$0 { addFailed = false; downloads.dismissError() } })) {
            Button(strings.ok, role: .cancel) { addFailed = false; downloads.dismissError() }
        } message: {
            Text(chinese ? "下载未完成。请检查网络或可用空间后重试。" : "The download could not be completed. Check your connection and available storage, then try again.")
        }
    }
    @ViewBuilder private var actions: some View {
        if let local = model.localBooks[book.id] {
            VStack(spacing: 8) {
                Text(BookProgressSummary(position: local.position).label(chinese: chinese)).font(.caption)
                HStack {
                    Button { onRead(local) } label: { Label(chinese ? "继续阅读" : "Continue Reading", systemImage: "book") }
                        .accessibilityIdentifier("bookstore.read")
                    Spacer()
                    Button { onListen(local) } label: { Label(chinese ? "继续听书" : "Continue Listening", systemImage: "headphones") }
                        .accessibilityIdentifier("bookstore.listen")
                }
                .frame(minHeight: 44)
            }
        } else if let task = downloads.records.first(where: { $0.catalogBookID == book.id && $0.phase != .cancelled && $0.phase != .ready }) {
            VStack(spacing: 10) {
                Text(task.statusLabel(chinese: chinese)).font(.callout)
                if task.phase == .downloading {
                    ProgressView(value: Double(task.receivedBytes), total: Double(task.expectedBytes))
                        .accessibilityLabel(chinese ? "下载进度" : "Download progress")
                        .accessibilityValue("\(Int(Double(task.receivedBytes) / Double(task.expectedBytes) * 100))%")
                }
                HStack {
                    if [.failed, .interrupted].contains(task.phase) {
                        Button { Task { await downloads.retry(task) } } label: { Label(chinese ? "重试下载" : "Retry Download", systemImage: "arrow.clockwise") }
                        Spacer()
                    }
                    Button(role: .destructive) { Task { await downloads.cancel(task) } } label: {
                        Label(chinese ? "取消下载" : "Cancel Download", systemImage: "xmark")
                    }
                }.frame(maxWidth: .infinity, minHeight: 44)
            }
        } else {
            Button {
                Task { do { try await downloads.add(book) } catch { addFailed = true } }
            } label: {
                Label(chinese ? "加入书架" : "Add to Library", systemImage: "plus")
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 48)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("bookstore.add")
        }
    }
}

extension CatalogCategory {
    var systemImage: String {
        switch id {
        case "classics": return "book"
        case "mystery": return "magnifyingglass"
        case "science-fiction": return "sparkles"
        case "adventure": return "flag"
        case "children": return "leaf"
        case "gothic": return "building.2"
        case "short-fiction": return "square.stack"
        case "nonfiction": return "lightbulb"
        default: return "books.vertical"
        }
    }
}

extension CatalogDownloadRecord {
    func statusLabel(chinese: Bool) -> String {
        switch phase {
        case .queued: return chinese ? "等待下载" : "Queued"
        case .waitingForNetwork: return chinese ? "等待网络" : "Waiting for Network"
        case .downloading:
            let percent = min(100, Int(Double(receivedBytes) / Double(expectedBytes) * 100))
            return chinese ? "下载中 \(percent)%" : "Downloading \(percent)%"
        case .verifying, .importing: return chinese ? "正在整理" : "Preparing Book"
        case .interrupted: return chinese ? "下载已中断，可重试" : "Download Interrupted"
        case .failed: return chinese ? "下载失败，可重试" : "Download Failed"
        case .ready: return chinese ? "已加入书架" : "In Library"
        case .cancelled: return chinese ? "已取消" : "Cancelled"
        }
    }
}

struct CatalogDownloadShelfView: View {
    @Environment(\.appStrings) private var strings
    @ObservedObject var model: BookstoreViewModel
    @ObservedObject private var coordinator: CatalogDownloadCoordinator
    let record: CatalogDownloadRecord
    let onOpen: () -> Void
    @ScaledMetric(relativeTo: .headline) private var titleReserveHeight: CGFloat = 46
    init(model: BookstoreViewModel, record: CatalogDownloadRecord, onOpen: @escaping () -> Void) {
        self.model = model; self.coordinator = model.downloads; self.record = record; self.onOpen = onOpen
    }
    private var current: CatalogDownloadRecord { coordinator.records.first { $0.id == record.id } ?? record }
    private var title: String { current.bookSnapshot?.title ?? (strings.language == .chinese ? "正在下载书籍" : "Book Download") }
    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 7) {
                ZStack(alignment: .bottom) {
                    CatalogBookCover(url: current.bookSnapshot.flatMap { model.coverURL(for: $0, thumbnail: true) }, title: title)
                    Text(current.statusLabel(chinese: strings.language == .chinese))
                        .font(.caption.weight(.semibold)).padding(8).frame(maxWidth: .infinity)
                        .background(DesignTokens.surfaceElevated.opacity(0.95))
                        .foregroundStyle(DesignTokens.onSurface)
                }.aspectRatio(0.72, contentMode: .fit).clipped()
                Text(title).font(.headline).foregroundStyle(DesignTokens.onSurface).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true).frame(minHeight: titleReserveHeight, alignment: .topLeading)
                Text(current.bookSnapshot?.authors.joined(separator: ", ") ?? "")
                    .font(.subheadline).foregroundStyle(DesignTokens.onSurfaceVariant).lineLimit(1)
                ProgressView(value: Double(current.receivedBytes), total: Double(current.expectedBytes)).frame(height: 3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(current.statusLabel(chinese: strings.language == .chinese))")
        .accessibilityIdentifier("library.download.\(record.id.uuidString)")
        .accessibilityAction(named: Text(strings.language == .chinese ? "取消下载" : "Cancel Download")) {
            Task { await coordinator.cancel(current) }
        }
    }
}

struct CatalogDownloadActionsView: View {
    @Environment(\.appStrings) private var strings
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var coordinator: CatalogDownloadCoordinator
    let record: CatalogDownloadRecord
    private var current: CatalogDownloadRecord { coordinator.records.first { $0.id == record.id } ?? record }
    var body: some View {
        NavigationView {
            VStack(alignment: .leading, spacing: 20) {
                Text(current.bookSnapshot?.title ?? "").font(.title2.bold())
                Text(current.statusLabel(chinese: strings.language == .chinese))
                if [.failed, .interrupted].contains(current.phase) {
                    Button { Task { await coordinator.retry(current); dismiss() } } label: {
                        Label(strings.language == .chinese ? "重试下载" : "Retry Download", systemImage: "arrow.clockwise")
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }.buttonStyle(.borderedProminent)
                }
                if ![.ready, .cancelled].contains(current.phase) {
                    Button(role: .destructive) { Task { await coordinator.cancel(current); dismiss() } } label: {
                        Label(strings.language == .chinese ? "取消下载" : "Cancel Download", systemImage: "xmark")
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }.buttonStyle(.bordered)
                }
                Spacer()
            }
            .padding(DesignTokens.edgeMargin)
            .background(DesignTokens.background.ignoresSafeArea())
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) {
                Button(strings.language == .chinese ? "完成" : "Done") { dismiss() }
            } }
        }.navigationViewStyle(.stack)
    }
}
