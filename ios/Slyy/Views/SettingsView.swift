import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 2) {
                    Text("settings.device").fontWeight(.semibold)
                    Text("settings.roles").font(.footnote).foregroundStyle(Palette.muted)
                    if let id = model.deviceId { Text(id).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.muted) }
                }
            }
            Section {
                Toggle(isOn: Binding(get: { model.lockApprovals }, set: { value in
                    // Turning the lock off is itself a decision that needs the owner
                    // present. Without a passcode there is nothing to confirm with.
                    if value {
                        model.lockApprovals = true
                    } else if !Presence.isAvailable {
                        model.lockApprovals = false
                    } else {
                        Task {
                            if await Presence.confirm(reason: localized("approval.unlock")) { model.lockApprovals = false }
                        }
                    }
                })) {
                    VStack(alignment: .leading) {
                        Text("settings.lock")
                        Text("settings.lock.hint").font(.footnote).foregroundStyle(Palette.muted)
                    }
                }
                Button(role: .destructive) { model.signOut() } label: {
                    VStack(alignment: .leading) {
                        Text("settings.signOut")
                        Text("settings.signOut.hint").font(.footnote).foregroundStyle(Palette.muted)
                    }
                }
            }
            Section { Text(localized("settings.version", model.version)).font(.footnote).foregroundStyle(Palette.muted) }
        }
    }
}
