import SwiftUI
import SafariServices

private struct AnalyticsCopy {
    let chinese: Bool
    var title: String { chinese ? "帮助改善简声" : "Help Improve LucidRead" }
    var explanation: String {
        chinese
        ? "是否允许收集页面访问、阅读与听书时长及功能使用结果，用于改善应用？统计使用独立随机标识，不收集书名、作者、文件名、书籍正文、朗读内容、传书码或硬件标识。"
        : "Allow usage statistics, including page visits, reading and listening time, and feature outcomes, to help improve the app? Statistics use a separate random identifier. We do not collect book titles, authors, file names, book or spoken text, transfer codes, or hardware identifiers."
    }
    var choiceNote: String {
        chinese ? "不同意不会影响阅读、听书或购买。你可以随时在设置中更改选择。"
        : "Declining does not affect reading, listening, or purchases. You can change your choice in Settings at any time."
    }
    var retention: String {
        chinese ? "关闭后立即停止后续采集并清除本地待上传数据。已上传的原始数据保留最多 60 天，日汇总保留最多 2 年；数据删除请求请通过隐私政策中的联系方式提出。"
        : "Turning this off stops future collection and clears pending data on this device. Uploaded raw events are retained for up to 60 days and daily summaries for up to 2 years. For deletion requests, use the contact details in the Privacy Policy."
    }
    var agree: String { chinese ? "同意统计并继续" : "Allow Statistics and Continue" }
    var decline: String { chinese ? "暂不同意并继续" : "Continue Without Statistics" }
    var collection: String { chinese ? "使用情况统计" : "Usage Statistics" }
    var privacySettings: String { chinese ? "隐私设置" : "Privacy Settings" }
    var collectionSettings: String { chinese ? "信息收集设置" : "Data Collection" }
}

struct AnalyticsConsentView: View {
    @ObservedObject var service: AnalyticsService
    @Environment(\.appStrings) private var strings
    @Environment(\.openURL) private var openURL
    @AccessibilityFocusState private var titleFocused: Bool
    @State private var document: AnalyticsLegalLink?
    private var copy: AnalyticsCopy { .init(chinese: strings.language == .chinese) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text(copy.title)
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($titleFocused)
                Text(copy.explanation)
                Text(copy.choiceNote)
                HStack(spacing: 24) {
                    Button(strings.privacyPolicy) { document = .init(url: LegalDocument.privacy.url) }
                    Button(strings.termsOfService) { document = .init(url: LegalDocument.terms.url) }
                }
                .buttonStyle(.plain)
                .foregroundStyle(DesignTokens.primary)
                Button {
                    Task { await service.chooseConsent(.granted) }
                } label: {
                    Text(copy.agree).frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("analytics.consent.allow")
                Button {
                    Task { await service.chooseConsent(.declined) }
                } label: {
                    Text(copy.decline).frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("analytics.consent.decline")
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(24)
            .disabled(service.isChangingConsent)
        }
        .background(DesignTokens.background.ignoresSafeArea())
        .foregroundStyle(DesignTokens.onSurface)
        .interactiveDismissDisabled()
        .accessibilityAddTraits(.isModal)
        .onAppear { titleFocused = true }
        .sheet(item: $document, onDismiss: { titleFocused = true }) { link in
            AnalyticsLegalBrowser(url: link.url).ignoresSafeArea()
        }
    }
}

struct AnalyticsPrivacyView: View {
    @ObservedObject var service: AnalyticsService
    @Environment(\.appStrings) private var strings
    @Environment(\.openURL) private var openURL
    private var copy: AnalyticsCopy { .init(chinese: strings.language == .chinese) }

    var body: some View {
        Form {
            Section {
                Button(strings.privacyPolicy) { openURL(LegalDocument.privacy.url) }
                    .foregroundStyle(DesignTokens.onSurface)
                NavigationLink(copy.collectionSettings) {
                    AnalyticsCollectionSettingsView(service: service)
                }
                .accessibilityIdentifier("settings.analytics")
            }
        }
        .navigationTitle(copy.privacySettings)
        .navigationBarTitleDisplayMode(.inline)
        .analyticsScreen(.settings)
    }
}

private struct AnalyticsCollectionSettingsView: View {
    @ObservedObject var service: AnalyticsService
    @Environment(\.appStrings) private var strings
    private var copy: AnalyticsCopy { .init(chinese: strings.language == .chinese) }

    var body: some View {
        Form {
            Section {
                Toggle(copy.collection, isOn: Binding(
                    get: { service.consent == .granted },
                    set: { enabled in
                        if enabled { service.requestConsent() }
                        else { Task { await service.chooseConsent(.declined) } }
                    }
                ))
                .disabled(service.isChangingConsent)
                .accessibilityIdentifier("settings.analytics.enabled")
            }
            Section {
                Text(copy.explanation)
                Text(copy.choiceNote)
                Text(copy.retention)
            }
        }
        .navigationTitle(copy.collectionSettings)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct AnalyticsLegalLink: Identifiable {
    let url: URL
    var id: URL { url }
}

private struct AnalyticsLegalBrowser: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}
