import SlyyCore
import SwiftUI

struct ApprovalsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("tab.approvals").font(.system(size: 26, weight: .semibold)).padding(.top, 20)
                if model.approvals.isEmpty {
                    Text("approvals.empty").foregroundStyle(Palette.muted)
                }
                ForEach(model.approvals, id: \.id) { approval in Card(approval: approval) }
            }
            .padding(14)
        }
        .background(Palette.paper)
    }
}

private struct Card: View {
    @EnvironmentObject private var model: AppModel
    let approval: ApprovalRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text([approval.kind.rawValue.uppercased(), approval.toolName, approval.agentName].compactMap { $0 }.joined(separator: " · "))
                .font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.muted)
            Text(approval.title ?? approval.summary).fontWeight(.semibold)
            if approval.title != nil { Text(approval.summary).font(.subheadline).foregroundStyle(Palette.muted) }
            if let question = approval.question { Text(question).font(.subheadline) }
            if let risk = approval.risk {
                Text(riskLabel(risk)).font(.footnote).foregroundStyle(risk == .high ? Palette.danger : Palette.muted)
            }
            HStack(spacing: 8) {
                ForEach(approval.allowedDecisions, id: \.self) { decision in
                    if let title = label(decision) {
                        let negative = decision == .deny || decision == .reject
                        Button { model.respond(approval, decision) } label: {
                            Text(title).fontWeight(.semibold).padding(.horizontal, 12).frame(minHeight: 40)
                        }
                        .foregroundStyle(negative ? Palette.ink : .white)
                        .background(negative ? Color.clear : Palette.blue)
                        .overlay(Rectangle().stroke(negative ? Palette.ink : Palette.blue))
                        .disabled(model.responding.contains(approval.id))
                        .opacity(model.responding.contains(approval.id) ? 0.5 : 1)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white)
    }

    private func riskLabel(_ risk: Risk) -> String {
        switch risk {
        case .low: return localized("approval.risk.low")
        case .medium: return localized("approval.risk.medium")
        case .high: return localized("approval.risk.high")
        case .unknown(let raw): return localized("approval.risk", raw)
        }
    }

    private func label(_ decision: ApprovalDecision) -> LocalizedStringKey? {
        switch decision {
        case .allowOnce: return "approval.allowOnce"
        case .allowSession: return "approval.allowSession"
        case .deny: return "approval.deny"
        case .approve: return "approval.approve"
        case .reject: return "approval.reject"
        case .unknown: return nil
        }
    }
}
