import SwiftUI
import SafariServices

struct AnalyticsCopy {
    let chinese: Bool
    var welcomeTitle: String { chinese ? "欢迎使用简声" : "Welcome to LucidRead" }
    var welcomeMessage: String {
        chinese ? "让阅读更轻松，让好故事随声相伴。我们重视你的隐私，也尊重你的每一个选择。"
        : "Enjoy a simpler way to read and listen. Your privacy matters, and your choices are always respected."
    }
    var consentSummary: String {
        chinese ? "你可以选择分享使用情况统计，帮助我们改善阅读与听书体验，包括页面访问、使用时长和功能使用结果。统计使用独立随机标识关联，不包含书籍内容、书名、文件名、传书码或硬件标识。"
        : "You can help improve the reading and listening experience by allowing usage statistics: page visits, time spent, and feature outcomes. Statistics are linked using a separate random identifier, never book content, titles, file names, transfer codes, or hardware identifiers."
    }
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
    var agree: String { chinese ? "同意并继续" : "Allow & Continue" }
    var decline: String { chinese ? "暂不允许" : "Not Now" }
    var collection: String { chinese ? "使用情况统计" : "Usage Statistics" }
    var privacySettings: String { chinese ? "隐私设置" : "Privacy Settings" }
    var collectionSettings: String { chinese ? "信息收集设置" : "Data Collection" }
}

struct AnalyticsConsentView: View {
    @ObservedObject var service: AnalyticsService
    @Environment(\.appStrings) private var strings
    @Environment(\.colorScheme) private var colorScheme
    @AccessibilityFocusState private var titleFocused: Bool
    @State private var document: AnalyticsLegalLink?
    private var copy: AnalyticsCopy { .init(chinese: strings.language == .chinese) }

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.height < 560
            VStack(spacing: compact ? 12 : 16) {
                welcomeHeader(compact: compact)
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 20) {
                        Text(copy.welcomeMessage)
                        Text(copy.consentSummary)
                            .foregroundStyle(DesignTokens.onSurfaceVariant)
                        Text(copy.choiceNote)
                            .foregroundStyle(DesignTokens.onSurfaceVariant)
                    }
                    .font(.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.trailing, 4)
                }
                .frame(minHeight: 0, maxHeight: 320)
                .layoutPriority(-1)
                .accessibilityIdentifier("analytics.consent.body")
                legalLinks
                consentActions(compact: compact)
            }
            .padding(compact ? 12 : 20)
            .frame(maxWidth: 480, maxHeight: min(760, max(0, geometry.size.height - 24)))
            .background(DesignTokens.surfaceElevated)
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.cardRadius))
            .disabled(service.isChangingConsent)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 24)
        }
        .background(DesignTokens.background.overlay(Color.black.opacity(0.25)).ignoresSafeArea())
        .foregroundStyle(DesignTokens.onSurface)
        .interactiveDismissDisabled()
        .accessibilityAddTraits(.isModal)
        .onAppear { titleFocused = true }
        .sheet(item: $document, onDismiss: { titleFocused = true }) { link in
            AnalyticsLegalBrowser(url: link.url).ignoresSafeArea()
        }
    }

    @ViewBuilder
    private func welcomeHeader(compact: Bool) -> some View {
        if compact {
            HStack(spacing: 12) {
                brandLogo(size: 36)
                welcomeTitle.font(.headline)
            }
            .frame(maxWidth: .infinity)
        } else {
            VStack(spacing: 12) {
                brandLogo(size: 56)
                welcomeTitle.font(.title2.bold())
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var welcomeTitle: some View {
        Text(copy.welcomeTitle)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused($titleFocused)
    }

    private func brandLogo(size: CGFloat) -> some View {
        Image(colorScheme == .dark ? "BrandLogoDark" : "BrandLogo")
            .resizable().scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    private var legalLinks: some View {
        HStack(spacing: 12) {
            Button { document = .init(url: LegalDocument.privacy.url) } label: {
                Text(strings.privacyPolicy).frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("analytics.consent.privacy")
            Button { document = .init(url: LegalDocument.terms.url) } label: {
                Text(strings.termsOfService).frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("analytics.consent.terms")
        }
        .font(.footnote.weight(.medium))
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .buttonStyle(.plain)
        .foregroundStyle(DesignTokens.primary)
    }

    private func consentActions(compact: Bool) -> some View {
        VStack(spacing: compact ? 8 : 12) {
            Button {
                Task { await service.chooseConsent(.granted) }
            } label: {
                Text(copy.agree)
                    .frame(maxWidth: .infinity, minHeight: compact ? 48 : 60)
                    .padding(.horizontal, 12)
                    .background(DesignTokens.primary, in: RoundedRectangle(cornerRadius: DesignTokens.cardRadius))
                    .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
            }
            .accessibilityIdentifier("analytics.consent.allow")
            Button {
                Task { await service.chooseConsent(.declined) }
            } label: {
                Text(copy.decline)
                    .frame(maxWidth: .infinity, minHeight: compact ? 48 : 60)
                    .padding(.horizontal, 12)
                    .background(DesignTokens.fieldBackground, in: RoundedRectangle(cornerRadius: DesignTokens.cardRadius))
                    .foregroundStyle(DesignTokens.onSurface)
            }
            .accessibilityHint(copy.choiceNote)
            .accessibilityIdentifier("analytics.consent.decline")
        }
        .font(.body.weight(.semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .buttonStyle(.plain)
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
