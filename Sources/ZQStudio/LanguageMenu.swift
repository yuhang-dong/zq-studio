import SwiftUI
import ZQCore

extension EnvironmentValues {
    @Entry var studioLanguage: AppLanguage = .english
}

struct LanguageMenu: View {
    @Environment(\.studioLanguage) private var t
    @Bindable var store: StudioStore

    var body: some View {
        Menu {
            Picker(t(.appLanguage), selection: $store.languagePreference) {
                Text(t(.systemLanguage)).tag(AppLanguage.system)
                Divider()
                ForEach(AppLanguage.allCases, id: \.self) { language in
                    Text(verbatim: language.name).tag(language.rawValue)
                }
            }.pickerStyle(.inline).labelsHidden()
        } label: {
            Label(t.name, systemImage: "globe").labelStyle(.titleAndIcon)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel(t(.appLanguage))
        .accessibilityValue(t.name)
        .help(t(.appLanguage))
    }
}
