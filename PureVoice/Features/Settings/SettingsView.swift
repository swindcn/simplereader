import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: PreferencesStore
    let bookID: UUID?
    let showsCloseButton: Bool
    let subscriptionStatus: PurchaseSubscriptionStatus
    let appVersionInfo: AppVersionInfo
    let onSubscriptionTapped: () -> Void
    let onVoiceSelectionOpened: () -> Void
    let onVoiceSelectionClosed: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appStrings) private var strings
    @Environment(\.appLanguage) private var language
    @Environment(\.openURL) private var openURL
    @Environment(\.analyticsService) private var analytics
    @State private var confirmsReset = false
    @State private var isSelectingVoice = false

    init(
        store: PreferencesStore,
        bookID: UUID? = nil,
        showsCloseButton: Bool = false,
        subscriptionStatus: PurchaseSubscriptionStatus = .notSubscribed,
        appVersionInfo: AppVersionInfo = .current(),
        onSubscriptionTapped: @escaping () -> Void = {},
        onVoiceSelectionOpened: @escaping () -> Void = {},
        onVoiceSelectionClosed: @escaping () -> Void = {}
    ) {
        self.store = store
        self.bookID = bookID
        self.showsCloseButton = showsCloseButton
        self.subscriptionStatus = subscriptionStatus
        self.appVersionInfo = appVersionInfo
        self.onSubscriptionTapped = onSubscriptionTapped
        self.onVoiceSelectionOpened = onVoiceSelectionOpened
        self.onVoiceSelectionClosed = onVoiceSelectionClosed
    }

    var body: some View {
        Form {
            if bookID == nil {
                Section {
                    Button(action: onSubscriptionTapped) {
                        HStack(spacing: 12) {
                            Text(strings.subscription)
                                .foregroundStyle(DesignTokens.onSurface)
                            Spacer(minLength: 16)
                            Text(subscriptionStatus.displayText(in: strings))
                                .foregroundStyle(DesignTokens.onSurfaceVariant)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(strings.subscription)
                    .accessibilityValue(subscriptionStatus.accessibilityText(in: strings))
                    .accessibilityHint(subscriptionStatus.isSubscribed ? "" : strings.purchaseNotice)
                    .accessibilityIdentifier("settings.subscription")
                }

                Section(strings.displaySection) {
                    Picker(strings.appLanguage, selection: appLanguageBinding) {
                        ForEach(AppLanguage.allCases, id: \.self) { languagePreference in
                            Text(languagePreference.title(in: language)).tag(languagePreference)
                        }
                    }
                    .accessibilityLabel(strings.appLanguage)
                    .accessibilityValue(store.global.appLanguage.title(in: language))
                    .accessibilityIdentifier("settings.appLanguage")

                    Picker(strings.appFontSize, selection: appFontSizeBinding) {
                        ForEach(AppFontSize.allCases, id: \.self) { size in
                            Text(size.title(in: language)).tag(size)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityLabel(strings.appFontSize)
                    .accessibilityValue(store.global.appFontSize.title(in: language))
                    .accessibilityIdentifier("settings.appFontSize")
                }
            }

            if let bookID {
                Section {
                    Toggle(strings.useGlobalSettings, isOn: usesGlobalForBookBinding(bookID: bookID))
                        .toggleStyle(.switch)
                        .accessibilityIdentifier("settings.useGlobal")
                }
            }

            Section(strings.readingSection) {
                Picker(strings.fontFamily, selection: fontFamilyBinding) {
                    ForEach(ReaderFontFamily.allCases, id: \.self) { family in
                        Text(family.title(in: language)).tag(family)
                    }
                }
                .accessibilityLabel(strings.fontFamily)
                .accessibilityValue(resolved.fontFamily.title(in: language))
                .accessibilityIdentifier("settings.fontFamily")

                valueSlider(
                    title: strings.fontSize,
                    value: fontScaleBinding,
                    range: 0.8 ... 2,
                    step: 0.1,
                    identifier: "settings.fontScale"
                )
                valueSlider(
                    title: strings.lineHeight,
                    value: lineHeightBinding,
                    range: 1 ... 2.2,
                    step: 0.1,
                    identifier: "settings.lineHeight"
                )

                Picker(strings.theme, selection: themeBinding) {
                    ForEach(ReaderTheme.allCases, id: \.self) { theme in
                        Text(theme.title(in: language)).tag(theme)
                    }
                }
                .accessibilityLabel(strings.theme)
                .accessibilityValue(resolved.theme.title(in: language))
                .accessibilityIdentifier("settings.theme")

                Picker(strings.readerMode, selection: layoutBinding) {
                    ForEach(ReaderLayout.allCases, id: \.self) { layout in
                        Text(layout.title(in: language)).tag(layout)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityLabel(strings.readerMode)
                .accessibilityValue(resolved.layout.title(in: language))
                .accessibilityIdentifier("settings.layout")
            }

            if bookID == nil {
                Section(strings.listeningSection) {
                    Button {
                        onVoiceSelectionOpened()
                        isSelectingVoice = true
                    } label: {
                        HStack {
                            Text(strings.defaultVoice)
                            Spacer(minLength: 16)
                            Text(selectedVoiceTitle).foregroundStyle(DesignTokens.onSurfaceVariant)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(strings.defaultVoice)
                    .accessibilityValue(selectedVoiceTitle)
                    .accessibilityIdentifier("settings.voice")

                    valueSlider(
                        title: strings.speechRate,
                        value: speechRateBinding,
                        range: 0.5 ... 2,
                        step: 0.25,
                        identifier: "settings.speechRate"
                    )
                }

                Section {
                    Button(strings.resetDefaults, role: .destructive) { confirmsReset = true }
                        .accessibilityIdentifier("settings.reset")
                }

                Section {
                    legalDocumentButton(.terms)
                    if let analytics {
                        NavigationLink {
                            AnalyticsPrivacyView(service: analytics)
                        } label: {
                            Text(strings.privacyPolicy)
                                .foregroundStyle(DesignTokens.onSurface)
                        }
                        .accessibilityIdentifier("settings.legal.privacy")
                    } else {
                        legalDocumentButton(.privacy)
                    }
                    appVersionButton
                }
            }
        }
        .hidingScrollContentBackgroundIfAvailable()
        .background(DesignTokens.background.ignoresSafeArea())
        .listRowBackground(DesignTokens.surfaceElevated)
        .foregroundStyle(DesignTokens.onSurface)
        .navigationTitle(bookID == nil ? strings.settingsTab : strings.bookSettingsTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if showsCloseButton {
                    Button(strings.done) { dismiss() }
                        .accessibilityIdentifier("settings.done")
                }
            }
        }
        .sheet(isPresented: $isSelectingVoice, onDismiss: onVoiceSelectionClosed) {
            VoiceSelectionView(voices: deviceVoices, selectedVoiceIdentifier: store.global.voiceIdentifier,
                refreshVoices: { deviceVoices }) { voiceBinding.wrappedValue = $0 ?? "" }
                .appLanguage(language)
        }
        .alert(strings.resetAllDefaultsTitle, isPresented: $confirmsReset) {
            Button(strings.resetDefaultConfirm, role: .destructive) { store.resetDefaults() }
                .accessibilityIdentifier("settings.reset.confirm")
            Button(strings.cancel, role: .cancel) {}
        } message: {
            Text(strings.resetDefaultsMessage)
        }
    }

    private var resolved: ReaderPreferences { store.resolved(for: bookID) }

    private var appVersionButton: some View {
        Button {
            openURL(appVersionInfo.updateURL)
        } label: {
            HStack {
                Text(strings.appVersion)
                    .foregroundStyle(DesignTokens.onSurface)
                Spacer(minLength: 16)
                Text(appVersionInfo.shortVersion)
                    .foregroundStyle(DesignTokens.onSurfaceVariant)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(appVersionInfo.displayText(in: strings))
        .accessibilityHint(strings.checkForUpdatesHint)
        .accessibilityIdentifier("settings.appVersion")
    }

    private func legalDocumentButton(_ document: LegalDocument) -> some View {
        Button {
            openURL(document.url)
        } label: {
            HStack {
                Text(document.title(in: strings))
                    .foregroundStyle(DesignTokens.onSurface)
                Spacer(minLength: 16)
                Image(systemName: "arrow.up.right")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(DesignTokens.onSurfaceVariant)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityLabel(document.title(in: strings))
        .accessibilityHint(document.url.absoluteString)
        .accessibilityIdentifier("settings.legal.\(document.identifier)")
    }

    private var appLanguageBinding: Binding<AppLanguage> {
        Binding(
            get: { store.global.appLanguage },
            set: { language in
                var global = store.global
                global.appLanguage = language
                store.setGlobal(global)
            }
        )
    }

    private var appFontSizeBinding: Binding<AppFontSize> {
        Binding(
            get: { store.global.appFontSize },
            set: { size in
                var global = store.global
                global.appFontSize = size
                store.setGlobal(global)
            }
        )
    }

    private var fontFamilyBinding: Binding<ReaderFontFamily> {
        readingBinding(\.fontFamily, override: \.fontFamily)
    }

    private var fontScaleBinding: Binding<Double> {
        readingBinding(\.fontScale, override: \.fontScale)
    }

    private var lineHeightBinding: Binding<Double> {
        readingBinding(\.lineHeight, override: \.lineHeight)
    }

    private var themeBinding: Binding<ReaderTheme> {
        readingBinding(\.theme, override: \.theme)
    }

    private var layoutBinding: Binding<ReaderLayout> {
        readingBinding(\.layout, override: \.layout)
    }

    private func readingBinding<Value>(
        _ globalKeyPath: WritableKeyPath<ReaderPreferences, Value>,
        override overrideKeyPath: WritableKeyPath<ReaderPreferencesOverride, Value?>
    ) -> Binding<Value> {
        Binding(
            get: { resolved[keyPath: globalKeyPath] },
            set: { value in
                if let bookID {
                    var override = store.override(for: bookID) ?? .init()
                    override[keyPath: overrideKeyPath] = value
                    store.setOverride(override, for: bookID)
                } else {
                    var global = store.global
                    global[keyPath: globalKeyPath] = value
                    store.setGlobal(global)
                }
            }
        )
    }

    private func usesGlobalForBookBinding(bookID: UUID) -> Binding<Bool> {
        Binding(
            get: { !store.hasOverride(for: bookID) },
            set: { usesGlobal in
                store.setUsesGlobal(usesGlobal, for: bookID)
            }
        )
    }

    private var voiceBinding: Binding<String> {
        Binding(
            get: { store.global.voiceIdentifier ?? "" },
            set: { identifier in
                var global = store.global
                global.voiceIdentifier = identifier.isEmpty ? nil : identifier
                store.setGlobal(global)
            }
        )
    }

    private var speechRateBinding: Binding<Double> {
        Binding(
            get: { store.global.speechRate },
            set: { rate in
                var global = store.global
                global.speechRate = rate
                store.setGlobal(global)
            }
        )
    }

    private func valueSlider(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double,
        identifier: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                Spacer()
                Text(decimalLabel(value.wrappedValue)).foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, step: step)
                .accessibilityLabel(title)
                .accessibilityValue(decimalLabel(value.wrappedValue))
                .accessibilityIdentifier(identifier)
        }
    }

    private func decimalLabel(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(value == value.rounded() ? 1 : 2)))
    }

    private var deviceVoices: [SpeechVoice] {
        ReadiumSpeechService.deviceVoices(preferredLanguage: nil) + PiperVoiceProvider.availableVoices
    }

    private var selectedVoiceTitle: String {
        guard let identifier = store.global.voiceIdentifier else { return strings.systemDefault }
        return deviceVoices.first { $0.identifier == identifier }?.name ?? strings.systemDefault
    }
}
