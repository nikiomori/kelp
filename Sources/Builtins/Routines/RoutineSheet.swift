import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// New Routine / Edit Routine: a sheet with the routine's name, agent, prompt and when it runs. It is a window of its
/// own, not an alert's accessory, because the form grows a row for Weekly and an alert keeps the size it opened with.
@MainActor
enum RoutineSheet {
    /// The routine as filled in; nil when cancelled.
    static func run(_ app: AppModel, repoId: String, editing: Routine? = nil) async -> Routine? {
        let agents = app.catalog.installed.map { (id: $0.id, name: $0.name) }
        let form = RoutineForm(
            editing ?? Routine(name: "", repoId: repoId, agent: app.catalog.defaultAgent, prompt: ""))
        let sheet = NSPanel(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        let host = NSHostingController(
            rootView: RoutineFormView(form: form, agents: agents, editing: editing != nil) { [weak sheet] r in
                if let sheet { sheet.sheetParent?.endSheet(sheet, returnCode: r) }
            })
        host.sizingOptions = [.minSize, .maxSize]   // the sheet follows the form, taller for Weekly's day
        sheet.contentViewController = host
        guard await runSheet(sheet) == .OK, form.valid else { return nil }
        return form.routine
    }
}

@MainActor
@Observable
final class RoutineForm {
    var routine: Routine
    init(_ routine: Routine) { self.routine = routine }
    /// Whether it is what Agents Overview comes back to, whose own agent answers.
    var overview: Bool { routine.chore == .overview }
    var valid: Bool {
        !routine.name.trimmingCharacters(in: .whitespaces).isEmpty
            && !routine.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && routine.once.map { $0 > Date() } != false
    }
}

struct RoutineFormView: View {
    private static let promptHeight: CGFloat = 72   // the prompt's field
    @Bindable var form: RoutineForm
    let agents: [(id: String, name: String)]
    let editing: Bool
    let end: (NSApplication.ModalResponse) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.inset) {   // a sheet's blocks stand apart as SheetForm's
            Text(editing ? String(localized: "Edit Routine") : String(localized: "New Routine")).font(
                .ui(TextSize.body, weight: .semibold))
            Text(
                form.overview
                    ? String(localized: "Agents Overview says this by itself at its time. It only reads and tells.")
                    : String(
                        localized:
                            "An agent on a schedule: at its time it starts with this prompt, in a group of its own.")
            )
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            fields
            HStack {
                Spacer()
                Button(String(localized: "Cancel")) { end(.cancel) }.keyboardShortcut(.cancelAction)
                Button(editing ? String(localized: "Save") : String(localized: "Create")) { end(.OK) }
                    .keyboardShortcut(.defaultAction).disabled(!form.valid)
            }
        }
        .padding(Metrics.sheetInset)
        .frame(width: Metrics.sheetWidth)
    }

    private var fields: some View {
        Form {
            TextField(String(localized: "Name"), text: $form.routine.name, prompt: Text("Morning triage"))
                .formField(Text("Name"))
            if !form.overview { who }
            TextEditor(text: $form.routine.prompt).font(.ui(TextSize.body)).frame(height: Self.promptHeight)
                .overlay(RoundedRectangle(cornerRadius: Metrics.radiusSM).stroke(Color(nsColor: .separatorColor)))
                .accessibilityLabel(Text("Prompt"))
                .formField(Text("Prompt"))
            RepeatFields(routine: $form.routine, offersOnce: form.overview)
            if !form.overview { onlyIf }
        }
        .formStyle(.columns)
    }

    @ViewBuilder private var who: some View {
        Picker(String(localized: "Agent"), selection: $form.routine.agent) {
            ForEach(agents, id: \.id) { Text($0.name).tag($0.id) }
            if !agents.contains(where: { $0.id == form.routine.agent }) {
                Text(form.routine.agent).tag(form.routine.agent)
            }
        }
        .formField(Text("Agent"))
        TextField(
            String(localized: "Model"),
            text: Binding(get: { form.routine.model ?? "" }, set: { form.routine.model = $0.isEmpty ? nil : $0 }),
            prompt: Text("The agent’s default")
        )
        .formField(Text("Model"))
    }

    @ViewBuilder private var onlyIf: some View {
        VStack(alignment: .leading, spacing: Metrics.gapTight) {
            TextField(
                String(localized: "Only If"),
                text: Binding(get: { form.routine.onlyIf ?? "" }, set: { form.routine.onlyIf = $0 })
            )
            .labelsHidden().font(.uiMono(TextSize.row)).autocorrectionDisabled()
            Text("This command prints something. The agent gets what it printed. Empty: always starts.")
                .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .formField(Text("Only If"))
        Toggle(String(localized: "Missed while the Mac slept: run once it wakes"), isOn: $form.routine.onWake)
    }
}

/// The fields for Repeat (Hourly · Daily · Weekdays · Weekly), at what time, and on which day. Once, for what Agents
/// Overview comes back to, has a date instead.
struct RepeatFields: View {
    @Binding var routine: Routine
    var offersOnce = false

    var body: some View {
        // Segments, not a segmented Picker: each segment as wide as its word, in any language.
        let every = Routine.Every.allCases
        Segments(
            labels: [
                String(localized: "Hourly"), String(localized: "Daily"), String(localized: "Weekdays"),
                String(localized: "Weekly")
            ] + (offersOnce ? [String(localized: "Once")] : []),
            name: String(localized: "Repeat"),
            selection: Binding {
                routine.once != nil ? every.count : every.firstIndex(of: routine.every) ?? 0
            } set: { index in
                // The Day row comes and goes, and the sheet with it, instead of jumping.
                let slide: Animation? = Motion.reduced ? nil : .easeOut(duration: Motion.base)
                withAnimation(slide) {
                    guard index < every.count else {
                        routine.once = routine.once ?? routine.next(after: Date())
                        return
                    }
                    (routine.every, routine.once) = (every[index], nil)
                }
            }
        )
        .fixedSize().accessibilityLabel(Text("Repeat"))
        .formField(Text("Repeat"))
        if let once = routine.once {
            DatePicker(
                String(localized: "At"), selection: Binding(get: { once }, set: { routine.once = $0 }), in: Date()...,
                displayedComponents: [.date, .hourAndMinute]
            )
            .formField(Text("At"))
        } else {
            times
        }
    }

    @ViewBuilder private var times: some View {
        if routine.every == .weekly {
            Picker(String(localized: "Day"), selection: $routine.weekday) {
                ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) }
            }
            .formField(Text("Day"))
        }
        if routine.every == .hourly {
            Picker(
                String(localized: "At minute"),
                selection: Binding(get: { routine.time % 60 }, set: { routine.time = $0 })
            ) {
                ForEach(Array(stride(from: 0, to: 60, by: 5)), id: \.self) { Text(String(format: ":%02d", $0)).tag($0) }
            }
            .formField(Text("At minute"))
        } else {
            DatePicker(
                String(localized: "At"),
                selection: Binding(get: { Routine.at(routine.time) }, set: { routine.time = Self.minutes($0) }),
                displayedComponents: .hourAndMinute
            )
            .formField(Text("At"))
        }
    }

    static func minutes(_ date: Date) -> Int {
        let components = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (components.hour ?? 0) * 60 + (components.minute ?? 0)
    }
}
