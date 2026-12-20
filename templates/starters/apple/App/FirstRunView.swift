#if MODULE_FIRST_RUN
import SwiftUI

/// Shows the first run until it is done, then the app.
struct FirstRunGate<Content: View>: View {
    let firstRun: FirstRun
    @ViewBuilder let content: Content

    var body: some View {
        ZStack {
            switch firstRun.phase {
            case .asking, .requesting: FirstRunView(firstRun: firstRun)
            case .done: content
            }
        }
        .phaseMotion(value: firstRun.phase)
    }
}

/// One question per screen. On iPhone and iPad each screen is a push, so the system's back button and swipe go back,
/// and the answers stay. On Mac the questions take turns on one page with Back and Continue at the bottom right, as the
/// Mac's own setup does: pages pushed on a stack showed through each other in a translucent window (seen 2026-12-20).
struct FirstRunView: View {
    let firstRun: FirstRun

    var body: some View {
        #if os(macOS)
        ZStack {
            screen(firstRun.index)
                .id(firstRun.index)
                .transition(.opacity)
        }
        .phaseMotion(value: firstRun.index)
        #else
        NavigationStack(path: path) {
            screen(0)
                .navigationDestination(for: Int.self) { screen($0) }
        }
        #endif
    }

    /// The screens above the first one: 1 for the second question, and so on.
    private var path: Binding<[Int]> {
        Binding(get: { Array(1..<firstRun.index + 1) }, set: { firstRun.back(to: $0.count) })
    }

    private func screen(_ index: Int) -> some View {
        let question = firstRun.questions[index]
        let answer = Binding<FirstRunAnswer?>(get: { firstRun.answers[question.id] }, set: { firstRun.answer(question, $0) })
        let title: LocalizedStringKey = index == firstRun.questions.count - 1 ? "Done" : "Next"
        var screen = FirstRunScreen(question: question, answer: answer, proceedTitle: title, proceed: { firstRun.next() })
        if question.isOptional {
            screen.skip = { firstRun.skip() }
        }
        if index > 0 {
            screen.back = { firstRun.back(to: index - 1) }
        }
        screen.notSaved = !firstRun.isSaved
        screen.ageRequested = { firstRun.beginAgeRequest() }
        screen.ageReceived = { firstRun.finishAgeRequest(question, $0) }
        #if os(iOS)
        return screen.materialPage(Product.themeButton == .native)
        #else
        // A Mac's grouped form lets what is behind it show through its rows, so the page stays plain.
        return screen
        #endif
    }
}

/// One question: its title, one control, and one leading action at the bottom, with a help line when the builder wrote one.
struct FirstRunScreen: View {
    let question: FirstRunQuestion
    @Binding var answer: FirstRunAnswer?
    let proceedTitle: LocalizedStringKey
    let proceed: () -> Void
    var skip: (() -> Void)?
    /// The question before, on Mac, where the questions share one page and Back sits beside the main action.
    var back: (() -> Void)?
    var isEditing = false
    /// True while the latest answer could not be written. The screen says so under the question.
    var notSaved = false
    var ageRequested: () -> Void = {}
    var ageReceived: (FirstRunAnswer) -> Void = { _ in }
    @Environment(\.isOnMaterialPage) private var isOnMaterialPage

    /// The first run shows the product's material only on iPhone and iPad, and only one made of textures. A finish,
    /// and any material on a Mac, leaves it plain, as the native form's material page does.
    private var showsMaterial: Bool {
        #if os(iOS)
        Product.material.allSatisfy(\.isTexture)
        #else
        false
        #endif
    }
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Group {
            if Product.themeButton == .native || Product.themeColors == nil {
                // In the main window the form lets a translucent Mac window show. The editor is a sheet, which is
                // already the one glass layer, so its form stays as it is.
                if isEditing { nativeForm } else { nativeForm.showingTheWindow() }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.spacing) {
                        FirstRunHeading(question: question)
                            .clearsMaterial()
                        if notSaved {
                            Text(FirstRun.notSaved).foregroundStyle(ThemeColor.quiet).clearsMaterial()
                        }
                        if showsControl {
                            control
                                .padding(Theme.inset)
                                .background(ThemeColor.surface, in: Theme.shape)
                                .clearsMaterial()
                        }
                    }
                    .padding(Theme.inset)
                    .foregroundStyle(ThemeColor.text)
                    .materialBackground(showsMaterial)
                }
                .background(ThemeColor.page)
            }
        }
        .phaseMotion(value: notSaved)
        .formStyle(.grouped)
        .safeAreaBar(edge: .bottom) {
            #if os(macOS)
            // A Mac's buttons are as wide as their words, at the bottom right, with Return for the main one. Apple's
            // Buttons page (read 2026-12-20): "In a dialog or a window that presents a choice, put the default button
            // on the trailing side". Skip stays at the leading side, away from the main action.
            HStack {
                if let skip { Button("Skip", action: skip) }
                Spacer()
                if let back { Button("Back", action: back) }
                action.themePrimaryButton(glass: !isEditing, highContrastTint: true)
            }
            .controlSize(.large)
            .padding()
            #else
            // The main action is the prominent button, and Skip is the second choice under it, at the same size in a
            // plainer style. Apple's Buttons page (read 2026-12-15) says "Use style — not size — to visually
            // distinguish the preferred choice among multiple options", and its Onboarding page says a flow that is
            // optional is a better one. Skip was a bar button, and the system keeps bar text at one size.
            VStack(spacing: Theme.spacing / 2) {
                // Glass in the main window, a solid fill in the editor's sheet, and a solid fill in the text color with
                // Increase Contrast, where the audit found the glass label too faint over the date picker.
                action.themePrimaryButton(glass: !isEditing, highContrastTint: true)
                if let skip {
                    // The buttons page asks for a hit region of at least 44 by 44 points, which this style does not give.
                    // The label is the text color and not the tint: the audit measured the tint at 3.85 to 1 on the
                    // grey under the bar, and WCAG 2.2 criterion 1.4.3 asks for 4.5 to 1 (read 2026-12-15).
                    Button(action: skip) {
                        Text("Skip").frame(maxWidth: .infinity, minHeight: Theme.target)
                    }
                    .themeRowButton()
                    .foregroundStyle(.primary)
                }
            }
            .controlSize(.large)
            .padding()
            .background {
                if Product.themeButton == .native {
                    Color.materialClearing(isOnMaterialPage).ignoresSafeArea()
                } else {
                    Rectangle().fill(ThemeColor.page).ignoresSafeArea()
                }
            }
            #endif
        }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private var nativeForm: some View {
        Form {
            Section {
                // The row keeps its insets: at zero, the section's rounded corner cuts the first letters.
                FirstRunHeading(question: question)
                    .listRowBackground(Color.materialClearing(isOnMaterialPage))
                if notSaved {
                    Text(FirstRun.notSaved)
                        .foregroundStyle(Color.secondary)
                }
            }
            if showsControl {
                Section {
                    control
                }
            }
        }
    }

    private var control: some View {
        FirstRunControl(question: question, answer: $answer, submit: submit, ageRequested: ageRequested, ageReceived: ageReceived)
    }

    /// Before an age is shared, the button at the bottom is the age question's only control.
    private var showsControl: Bool {
        if case .age = question.kind { answer != nil } else { true }
    }

    @ViewBuilder
    private var action: some View {
        #if FIRST_RUN_AGE
        if case .age(let gates) = question.kind, answer == nil {
            FirstRunAgeButton("Share Age Range", gates: gates, requested: ageRequested, received: ageReceived)
        } else {
            proceedButton
        }
        #else
        proceedButton
        #endif
    }

    private var proceedButton: some View {
        Button(action: proceed) {
            Group {
                if contrast == .increased {
                    Text(proceedTitle).foregroundStyle(.background)
                } else {
                    Text(proceedTitle).readableOnAccent()
                }
            }
            .fillsActionBar()
        }
        .keyboardShortcut(.defaultAction)
        .disabled(!question.accepts(answer))
    }

    private func submit() {
        if question.accepts(answer) { proceed() }
    }
}

/// The question, and its help line when there is one, at the person's text size, wrapping and never cut off.
struct FirstRunHeading: View {
    let question: FirstRunQuestion

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing / 2) {
            FirstRunTitle(title: question.title)
            if let help = question.help {
                // With Increase Contrast on, the audit found the hierarchical `.secondary` style too faint on this
                // background (2026-12-14), and it passed the system's secondary label color.
                Text(help)
                    .foregroundStyle(Color.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct FirstRunTitle: View {
    let title: LocalizedStringResource

    var body: some View {
        Text(title)
            .themeFont(.largeTitle, weight: .bold)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The one control for a question. System controls only.
struct FirstRunControl: View {
    let question: FirstRunQuestion
    @Binding var answer: FirstRunAnswer?
    let submit: () -> Void
    let ageRequested: () -> Void
    let ageReceived: (FirstRunAnswer) -> Void

    var body: some View {
        switch question.kind {
        case .choice(let choices):
            Picker(selection: chosen) {
                ForEach(choices) { choice in
                    Text(choice.title).tag(String?.some(choice.id))
                }
            } label: {
                Text(question.title)
            }
            .pickerStyle(.inline)
            .labelsHidden()
        case .date:
            picker(DatePicker(selection: day, displayedComponents: .date) { Text(question.title) })
                // The picker shows a day from the start, so that day is the answer until the person moves it.
                .onAppear { if answer == nil { answer = .day(FirstRunDay(.now)) } }
        case .birthDate:
            picker(DatePicker(selection: day, in: Self.oldestBirthDate...Date.now, displayedComponents: .date) { Text(question.title) })
        case .text:
            TextField(text: text, prompt: Text(verbatim: "")) { Text(question.title) }
                .accessibilityLabel(Text(question.title))
                .labelsHidden()
                #if os(macOS)
            // In a Mac form a field with no label and no prompt draws nothing at all, so a person could not find it.
            .textFieldStyle(.roundedBorder)  // allow var-roundedBorder: .bordered needs macOS 27, the floor is 26, and the 27.3 SDK has no textInputBorderShape
                #endif
                .submitLabel(.done)
                .onSubmit(submit)
        case .age:
            #if FIRST_RUN_AGE
            FirstRunAgeStatus(question: question, answer: answer, requested: ageRequested, received: ageReceived)
            #else
            EmptyView()
            #endif
        }
    }

    private static let oldestBirthDate = FirstRunDay(year: 1900, month: 1, day: 1).date()

    private func picker(_ picker: DatePicker<Text>) -> some View {
        picker
            .labelsHidden()
            #if os(iOS)
        .frame(maxWidth: .infinity)
        .datePickerStyle(.wheel)
            #else
        .frame(maxWidth: .infinity, alignment: .leading)
            #endif
    }

    private var chosen: Binding<String?> {
        Binding(
            get: { if case .choice(let id) = answer { id } else { nil } },
            set: { answer = $0.map(FirstRunAnswer.choice) })
    }

    private var day: Binding<Date> {
        Binding(
            get: { if case .day(let day) = answer { day.date() } else { .now } },
            set: { answer = .day(FirstRunDay($0)) })
    }

    private var text: Binding<String> {
        Binding(
            get: { if case .text(let text) = answer { text } else { "" } },
            set: { answer = $0.isEmpty ? nil : .text($0) })
    }
}

extension FirstRunQuestion {
    /// The answer in words, for Settings and the age question.
    func summary(of answer: FirstRunAnswer?) -> Text {
        switch answer {
        case .choice(let chosen):
            if case .choice(let choices) = kind, let choice = choices.first(where: { $0.id == chosen }) {
                Text(choice.title)
            } else {
                Text("Not answered")
            }
        case .day(let day): Text(day.date(), format: .dateTime.year().month().day())
        case .text(let text): Text(verbatim: text)
        case .ageRange(let from?, let through?): Text("\(from) to \(through)")
        case .ageRange(nil, let through?): Text("\(through) or younger")
        case .ageRange(let from?, nil): Text("\(from) or older")
        case .ageRange(nil, nil): Text("Shared")
        case .ageNotShared: Text("Not shared")
        case nil: Text("Not answered")
        }
    }
}

/// The answers, in Settings: change one, or delete them all.
struct FirstRunSettings: View {
    @Environment(FirstRun.self) private var firstRun: FirstRun?
    @State private var editing: String?
    @State private var asksToDelete = false

    var body: some View {
        if let firstRun, !firstRun.questions.isEmpty {
            Section("Your Answers") {
                if firstRun.savedByNewer {
                    Text("Update \(Product.name) to see your answers. A newer version saved them, and they are safe on this device.")
                } else {
                    ForEach(firstRun.questions) { question in
                        // A button draws its label in the accent color, which makes the question look like a link.
                        // Settings draws a row that opens something with its title in the label color, its value in
                        // the secondary color, and a chevron after the value.
                        Button {
                            editing = question.id
                        } label: {
                            LabeledContent {
                                HStack(spacing: Theme.gap(8)) {
                                    question.summary(of: firstRun.answers[question.id])
                                    Image(systemName: "chevron.forward")
                                        .themeFont(.footnote, weight: .semibold)
                                        .foregroundStyle(.tertiary)
                                        .accessibilityHidden(true)
                                }
                            } label: {
                                Text(question.title)
                            }
                        }
                        .foregroundStyle(.primary)
                    }
                }
                Button("Delete Answers", role: .destructive) {
                    asksToDelete = true
                }
                .foregroundStyle(.destructiveText)
                .confirmationDialog("Delete Your Answers?", isPresented: $asksToDelete, titleVisibility: .visible) {
                    Button("Delete Answers", role: .destructive) { firstRun.erase() }
                } message: {
                    Text("The app asks its first questions again.")
                }
                .sheet(isPresented: isEditing) {
                    if let question = firstRun.questions.first(where: { $0.id == editing }) {
                        FirstRunEditor(firstRun: firstRun, question: question)
                    }
                }
                if firstRun.eraseFailed {
                    Text("Choose Delete Answers again. Some of your answers could not be deleted.")
                }
                if !firstRun.isSaved {
                    Text(FirstRun.notSaved)
                }
            }
        }
    }

    private var isEditing: Binding<Bool> {
        Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })
    }
}

/// One question again, from Settings. Done keeps the change; Cancel keeps the old answer.
private struct FirstRunEditor: View {
    let firstRun: FirstRun
    let question: FirstRunQuestion
    @State private var draft: FirstRunAnswer?
    @Environment(\.dismiss) private var dismiss

    init(firstRun: FirstRun, question: FirstRunQuestion) {
        self.firstRun = firstRun
        self.question = question
        _draft = State(initialValue: firstRun.answers[question.id])
    }

    var body: some View {
        NavigationStack {
            FirstRunScreen(
                question: question, answer: $draft, proceedTitle: "Done", proceed: keep, isEditing: true, ageReceived: { draft = $0 }
            )
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 480)
        #endif
    }

    private func keep() {
        firstRun.answer(question, draft)
        dismiss()
    }
}
extension View {
    /// The main action's label fills the bar on iPhone and iPad, where it is the width of the screen. On Mac a button is
    /// as wide as its words.
    func fillsActionBar() -> some View {
        #if os(macOS)
        self
        #else
        frame(maxWidth: .infinity)
        #endif
    }
}
#endif
