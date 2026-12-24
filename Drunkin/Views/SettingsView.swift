import SwiftUI

enum AppLinks {
    static let privacy = URL(string: "https://rejiii1.github.io/drunkin-ios/privacy.html")!
    static let support = URL(string: "https://rejiii1.github.io/drunkin-ios/support.html")!
    static let helpline = URL(string: "tel:18006624357")!
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(BarStore.self) private var bar
    @State private var wiping: Wipe?

    private enum Wipe { case tastings, bar }

    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(v) (\(b))"
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Logo(size: 56)
                    VStack(alignment: .leading) {
                        Text("Drunkin").font(.display(.title2))
                        Text("Version \(version)").font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
            }
            .listRowBackground(Theme.card)

            BarSettingsSections()

            Group { about }.listRowBackground(Theme.card)
        }
        .screen()
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(wiping == .bar ? "Delete your home bar?" : "Delete all tastings?",
                            isPresented: Binding(get: { wiping != nil }, set: { if !$0 { wiping = nil } }),
                            titleVisibility: .visible, presenting: wiping) { what in
            Button(what == .bar ? "Delete my bar everywhere" : "Delete all tastings", role: .destructive) {
                switch what {
                case .tastings: model.deleteEverything(); model.say("All tastings deleted")
                case .bar: bar.deleteEverything(); model.say("Your home bar is empty")
                }
                dismiss()
            }
        } message: { what in
            Text(what == .bar
                 ? "Every bottle, pour, photo and note goes, from iCloud and your other devices too. This can't be undone. Use Back up everything on the More tab first if you might want it back."
                 : "This can't be undone. Share any tastings you want to keep first.")
        }
    }

    @ViewBuilder private var about: some View {
        Section {
            Text("Drunkin has no accounts, no servers, no ads, no analytics and no tracking. Your tastings are stored only on this phone. Your home bar shelf syncs through your own iCloud account, so only you can see it. They're shared only with phones you let join your table, and as files you choose to send.")
            Link("Privacy policy", destination: AppLinks.privacy)
        } header: {
            Text("Privacy")
        }

        Section {
            Text("Drunkin is for adults of legal drinking age. Pour small, drink water between pours, and never drink and drive.")
            Link("Free, confidential help: SAMHSA 1-800-662-4357", destination: AppLinks.helpline)
        } header: {
            Text("Drink responsibly")
        } footer: {
            Text("US National Helpline, 24/7, 365 days a year.")
        }

        Section("Help") {
            Link("Support", destination: AppLinks.support)
            VStack(alignment: .leading, spacing: 6) {
                Text("Phones can't find each other?").font(.headline)
                Text("Keep Drunkin open on the host's phone, turn on Bluetooth and Wi-Fi (you don't need to be on a network), and allow Local Network for Drunkin in Settings → Privacy & Security → Local Network.")
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
            Button("Open iPhone Settings for Drunkin") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
        }

        Section {
            Button("Delete all tastings", role: .destructive) { wiping = .tastings }
            Button("Delete my home bar", role: .destructive) { wiping = .bar }
        } header: {
            Text("Start over")
        } footer: {
            Text("Tastings are the nights you scored with friends; other phones keep their copies. Your home bar is your bottles, log, hunt list and recipes, on every device that shares your iCloud.")
        }
    }
}
