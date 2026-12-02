import StarkLabCore
import SwiftUI

/// Lists, runs and edits routines in the control window.
struct RoutinesPanel: View {
    @Environment(RoutineStore.self) private var store
    @Environment(AssistantSession.self) private var session

    /// The routine being edited, if any.
    @State private var draft: Draft?
    // The text being edited, bound directly to the fields.
    @State private var nameText = ""
    @State private var stepsText = ""

    private struct Draft {
        let id: UUID
        let isNew: Bool
        var problems: [String] = []
        var isConfirmingDelete = false
    }

    private func edit(_ routine: Routine, isNew: Bool) {
        nameText = routine.name
        stepsText = routine.steps.joined(separator: "\n")
        draft = Draft(id: routine.id, isNew: isNew)
    }

    var body: some View {
        HUDPanel(title: "ROUTINES") {
            if draft != nil {
                editor
            } else {
                list
            }
        }
        .font(Theme.body(12))
        .foregroundStyle(Theme.textPrimary)
    }

    @ViewBuilder
    private var list: some View {
        if store.routines.isEmpty {
            note("No routines yet.")
        }
        ForEach(store.routines) { routine in
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(routine.name).lineLimit(1)
                    note(routine.steps.joined(separator: " → "))
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                Button("EDIT") { edit(routine, isNew: false) }
                // Goes through the same path as saying the name.
                Button("RUN") { session.send(routine.name) }
            }
            .buttonStyle(HUDButtonStyle())
        }
        note("Say or type a routine's name, such as “start study mode”.")
        Button {
            edit(Routine(name: "", steps: []), isNew: true)
        } label: {
            Text("NEW ROUTINE").frame(maxWidth: .infinity)
        }
        .buttonStyle(HUDButtonStyle())
        .disabled(store.routines.count >= RoutineRules.maximumRoutines)
    }

    @ViewBuilder
    private var editor: some View {
        TextField("Name, such as Study mode", text: $nameText)
            .textFieldStyle(.roundedBorder)
            .accessibilityLabel("Routine name")
        note("One command per line, as you would type it:")
        TextEditor(text: $stepsText)
            .font(Theme.readout(12))
            .scrollContentBackground(.hidden)
            .padding(6)
            .frame(height: 120)
            .background(Theme.background.opacity(0.8))
            .border(Theme.hairline)
            .accessibilityLabel("Routine commands")
        ForEach(draft?.problems ?? [], id: \.self) { problem in
            Text(problem)
                .foregroundStyle(Theme.warning)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        HStack(spacing: 8) {
            Button { save() } label: { Text("SAVE").frame(maxWidth: .infinity) }
            Button { draft = nil } label: { Text("CANCEL").frame(maxWidth: .infinity) }
        }
        .buttonStyle(HUDButtonStyle())
        if draft?.isNew == false {
            // Two presses, so a routine isn't lost by accident.
            Button {
                if draft?.isConfirmingDelete == true, let id = draft?.id {
                    store.delete(id)
                    draft = nil
                } else {
                    draft?.isConfirmingDelete = true
                }
            } label: {
                Text(draft?.isConfirmingDelete == true ? "PRESS AGAIN TO DELETE" : "DELETE")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(HUDButtonStyle())
        }
    }

    private func save() {
        guard let current = draft else { return }
        let problems = store.save(Routine(
            id: current.id, name: nameText, steps: Routine.steps(from: stepsText)))
        if problems.isEmpty {
            draft = nil
        } else {
            draft?.problems = problems
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(Theme.body(11))
            .foregroundStyle(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
