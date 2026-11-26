import SlyyCore
import SwiftUI

struct ChatView: View {
    @EnvironmentObject private var model: AppModel
    let chat: OpenChat
    @State private var draft = ""

    private var busy: Bool { chat.status == .running || chat.status == .waitingPermission }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { model.closeChat() } label: { Text(verbatim: "‹ ") + Text("chat.back") }.foregroundStyle(Palette.ink)
                Text(chat.title.isEmpty ? localized("chat.untitled") : chat.title).fontWeight(.semibold).lineLimit(1)
                Spacer()
            }
            .padding(12)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(chat.rows) { row in RowView(row: row).id(row.id) }
                    }
                    .padding(14)
                }
                .onChange(of: chat.rows.last) { _ in
                    if let last = chat.rows.last { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
            if busy {
                Text(chat.status == .running ? LocalizedStringKey("status.running") : LocalizedStringKey("status.waiting"))
                    .font(.footnote).foregroundStyle(Palette.blue)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("chat.input.hint", text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    .padding(10)
                    .overlay(Rectangle().stroke(Palette.line))
                if busy && draft.isEmpty {
                    Button("chat.stop") { model.stop() }.buttonStyle(InkButton())
                } else {
                    Button("chat.send") {
                        if model.send(draft.trimmingCharacters(in: .whitespacesAndNewlines)) { draft = "" }
                    }
                    .buttonStyle(InkButton())
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(10)
        }
        .background(Color.white)
    }
}

private struct RowView: View {
    let row: ChatRow

    var body: some View {
        switch row.kind {
        case .user:
            HStack {
                Spacer(minLength: 60)
                Text(row.text).foregroundStyle(.white).padding(12).background(Palette.ink)
            }
        case .assistant:
            Text(row.text + (row.streaming ? " ▍" : "")).textSelection(.enabled)
        case .tool:
            Text(localized("chat.tool", row.text))
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Palette.muted)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .overlay(Rectangle().stroke(Palette.line))
        }
    }
}

struct InkButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.semibold)
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(Palette.ink.opacity(configuration.isPressed ? 0.8 : 1))
    }
}
