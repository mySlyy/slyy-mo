import SlyyCore
import SwiftUI

struct ChatsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("tab.chats").font(.system(size: 26, weight: .semibold))
                Spacer()
                Button("chats.new") { model.newChat() }.foregroundStyle(Palette.blue)
            }
            .padding(EdgeInsets(top: 20, leading: 18, bottom: 8, trailing: 18))
            if model.sessions.isEmpty {
                Text("chats.empty").foregroundStyle(Palette.muted).padding(18)
            }
            List(model.sessions, id: \.id) { session in
                Button { model.open(session) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(session.title.isEmpty ? localized("chat.untitled") : session.title)
                            .fontWeight(.semibold)
                            .lineLimit(1)
                            .foregroundStyle(Palette.ink)
                        switch session.status {
                        case .running: Text("status.running").font(.footnote).foregroundStyle(Palette.muted)
                        case .waitingPermission: Text("status.waiting").font(.footnote).foregroundStyle(Palette.blue)
                        default: if let label = session.workspaceLabel { Text(label).font(.footnote).foregroundStyle(Palette.muted) }
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            .listStyle(.plain)
        }
        .background(Color.white)
    }
}
