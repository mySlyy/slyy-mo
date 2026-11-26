import SlyyCore
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        switch model.link {
        case .unpaired, .revoked:
            PairView(revoked: model.link == .revoked)
        case .connecting, .online, .offline:
            VStack(spacing: 0) {
                if model.link != .online {
                    Text(model.link == .connecting ? LocalizedStringKey("conn.connecting") : LocalizedStringKey("conn.offline"))
                        .font(.footnote)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(Palette.ink)
                }
                if let notice = model.notice {
                    NoticeBar(text: notice) { model.notice = nil }
                }
                if let chat = model.chat {
                    ChatView(chat: chat)
                } else {
                    TabView {
                        ChatsView().tabItem { Label("tab.chats", systemImage: "bubble.left") }
                        ApprovalsView()
                            .tabItem { Label("tab.approvals", systemImage: "checkmark.shield") }
                            .badge(model.approvals.count)
                        SettingsView().tabItem { Label("tab.settings", systemImage: "gearshape") }
                    }
                }
            }
        }
    }
}

/// A failed action, in the danger colour, until the user dismisses it.
private struct NoticeBar: View {
    let text: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(text).font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.footnote.weight(.semibold))
            }
            .accessibilityLabel(Text("notice.dismiss"))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Palette.danger)
    }
}
