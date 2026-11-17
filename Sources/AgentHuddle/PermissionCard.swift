import SwiftUI
import HuddleCore

struct PermissionCard: View {
    @EnvironmentObject var store: SessionStore
    @EnvironmentObject var ui: UIState
    let id: String
    let toolName: String
    let detail: String
    let title: String
    let since: Date?

    private var lines: Int { detail.split(separator: "\n", omittingEmptySubsequences: false).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(toolName.uppercased()).font(Theme.caption.weight(.bold)).tracking(0.6).foregroundColor(Theme.attention)
            ScrollView {
                Text(detail).font(Theme.mono).foregroundColor(.white).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
            }
            .frame(maxHeight: 180)
            .fixedSize(horizontal: false, vertical: true)
            .background(RoundedRectangle(cornerRadius: Theme.insetRadius, style: .continuous).fill(Theme.inset))
            if lines > 1 { Text("\(lines) lines — scroll to read all").font(Theme.caption).foregroundColor(Theme.dim) }
            HStack(spacing: 8) {
                PillButton(label: "Allow", prominent: true, help: "Allow \(toolName) for \(title)") { store.resolvePermission(id: id, allow: true) }
                    .disabled(!ui.armed.contains(id))
                PillButton(label: "Deny", help: "Deny \(toolName) for \(title)") { store.resolvePermission(id: id, allow: false) }
                    .disabled(!ui.armed.contains(id))
                Spacer(minLength: 0)
                PillButton(label: "In app", quiet: true, help: "Decide \(toolName) for \(title) in the Claude app instead") { store.passthrough(id: id) }
            }
        }
        .id(id)
        .onAppear { ui.arm(id: id, since: since) }
    }
}
