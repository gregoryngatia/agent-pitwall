import SwiftUI
import HuddleCore

struct QuestionCard: View {
    @EnvironmentObject var store: SessionStore
    @EnvironmentObject var ui: UIState
    let id: String
    let questions: [Question]
    let title: String
    let since: Date?
    private var chosen: [Int: Int] { ui.chosen[id] ?? [:] }   // question index -> option index

    private var hasMulti: Bool { questions.contains { $0.multiSelect } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(questions.enumerated()), id: \.offset) { qi, q in
                VStack(alignment: .leading, spacing: 5) {
                    Text(q.text).font(Theme.body.weight(.semibold)).foregroundColor(.white)
                    if !hasMulti { ForEach(Array(q.options.enumerated()), id: \.offset) { option(qi, q, $0, $1) } }
                }
            }
            HStack(spacing: 8) {
                if !hasMulti {
                    PillButton(label: "Send", prominent: true, help: "Send your answers for \(title)") { send() }
                        .disabled(!ui.armed.contains(id) || !questions.indices.allSatisfy { chosen[$0] != nil })
                }
                PillButton(label: "In app", quiet: true, help: "Answer for \(title) in the Claude app instead") { store.passthrough(id: id) }
            }
        }
        .id(id)
        .onAppear { ui.arm(id: id, since: since) }
    }

    private func send() {
        var answers: [String: String] = [:]
        for (qi, oi) in chosen where questions.indices.contains(qi) && questions[qi].options.indices.contains(oi) {
            answers[questions[qi].text] = questions[qi].options[oi].label
        }
        store.answerQuestion(id: id, answers: answers)
    }

    private func option(_ qi: Int, _ q: Question, _ oi: Int, _ o: QuestionOption) -> some View {
        let on = chosen[qi] == oi
        return Button { ui.chosen[id, default: [:]][qi] = oi } label: {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundColor(on ? Theme.accent : Theme.dim)
                VStack(alignment: .leading, spacing: 1) {
                    Text(o.label).font(Theme.body).foregroundColor(.white)
                    if !o.description.isEmpty { Text(o.description).font(Theme.caption).foregroundColor(Theme.dim).lineLimit(2) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.insetRadius, style: .continuous).fill(on ? Theme.accent.opacity(0.15) : Theme.inset))
            .overlay(RoundedRectangle(cornerRadius: Theme.insetRadius, style: .continuous).strokeBorder(on ? Theme.accent.opacity(0.6) : Color.clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(o.label) for \(q.text)")
        .accessibilityAddTraits(on ? .isSelected : [])
        .help(o.description.isEmpty ? o.label : o.description)
    }
}
