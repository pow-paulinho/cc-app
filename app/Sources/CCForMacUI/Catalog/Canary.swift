import CCDesign
import CCTokens
import SwiftUI

/// The canary: SwiftUI's standard controls, which AppKit draws, in one window. Each is
/// one a screen will use: a focused text field, a default button, progress, a list, a
/// table and a scroll view. A picture without one of them is a picture the renderer got
/// wrong, before any screen depends on it.
public enum CCCanary {
    public static let screen = CCScreen(
        id: "canary", title: "Standard controls", minimumSize: CGSize(width: 900, height: 640))

    public static let entry = CCCatalogEntry(
        screen: screen,
        states: [
            CCCatalogState("default") { CCCanaryView(model: CCCanaryModel()) }
        ],
        showsFocus: true)
}

/// The canary's fixture data, and what its controls change.
@MainActor
public final class CCCanaryModel: ObservableObject {
    /// A row of the table: a task on the board.
    public struct Row: Identifiable, Hashable, Sendable {
        public let id: String
        public let title: String
        public let state: String
    }

    @Published public var title = "Windows and pictures"
    @Published public var branch = "task/CC-12-windows-and-pictures"
    @Published public var selectedState: String? = "In Review"
    @Published public var selectedRow: Row.ID? = "CC-12"
    /// How many times Save was pressed.
    @Published public private(set) var saves = 0

    public let states = ["Triage", "Todo", "In Progress", "In Review", "Done"]
    public let rows = [
        Row(id: "CC-2", title: "The core, and the app's one link to it", state: "Done"),
        Row(id: "CC-10", title: "The app icon and the menu bar mark", state: "Done"),
        Row(id: "CC-11", title: "Native design tokens", state: "Done"),
        Row(id: "CC-12", title: "Windows and pictures", state: "In Review"),
    ]
    /// Enough lines that the log scrolls.
    public let log = (1...24).map { line in
        "\(line < 10 ? "0" : "")\(line) core answered hello: cc-core 0.1.0, protocol 1"
    }
    public let progress = 0.6

    public init() {}

    public func save() {
        saves += 1
    }
}

/// The canary's controls, laid out as a screen would lay them out.
public struct CCCanaryView: View {
    @ObservedObject private var model: CCCanaryModel
    @FocusState private var focus: Field?

    private enum Field: Hashable {
        case title
        case branch
    }

    public init(model: CCCanaryModel) {
        self.model = model
    }

    public var body: some View {
        CCPage("Standard controls", lede: "SwiftUI's own controls, as AppKit draws them: a picture that misses one was drawn wrong.") {
            HStack(alignment: .top, spacing: CCSpace.space8) {
                form
                    .frame(width: 300, alignment: .leading)
                VStack(alignment: .leading, spacing: CCSpace.space4) {
                    List(model.states, id: \.self, selection: $model.selectedState) { state in
                        Text(state)
                    }
                    .frame(height: 140)
                    Table(model.rows, selection: $model.selectedRow) {
                        TableColumn("Task") { (row: CCCanaryModel.Row) in Text(row.id) }
                        TableColumn("Title") { (row: CCCanaryModel.Row) in Text(row.title) }
                        TableColumn("State") { (row: CCCanaryModel.Row) in Text(row.state) }
                    }
                    .frame(height: 140)
                    logView
                }
            }
        }
        .font(CCTextStyle.body.font)
        .defaultFocus($focus, .title)
        .onAppear { focus = .title }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: CCSpace.space5) {
            VStack(alignment: .leading, spacing: CCSpace.space1) {
                Text("Title").ccTextStyle(.small, color: CCColor.textSecondary)
                TextField("The task's title", text: $model.title)
                    .focused($focus, equals: .title)
            }
            VStack(alignment: .leading, spacing: CCSpace.space1) {
                Text("Branch").ccTextStyle(.small, color: CCColor.textSecondary)
                TextField("The task's branch", text: $model.branch)
                    .focused($focus, equals: .branch)
            }
            HStack(spacing: CCSpace.space3) {
                Button("Save") { model.save() }
                    .keyboardShortcut(.defaultAction)
                Text(saved).ccTextStyle(.small, color: CCColor.textSecondary)
            }
            VStack(alignment: .leading, spacing: CCSpace.space2) {
                Text("Reading the board").ccTextStyle(.small, color: CCColor.textSecondary)
                ProgressView(value: model.progress)
                HStack(spacing: CCSpace.space2) {
                    ProgressView().controlSize(.small)
                    Text("Waiting for the core").ccTextStyle(.small, color: CCColor.textSecondary)
                }
            }
        }
    }

    private var logView: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusMd)
        return ScrollView {
            VStack(alignment: .leading, spacing: CCSpace.space1) {
                ForEach(Array(model.log.enumerated()), id: \.offset) { _, line in
                    Text(line).ccTextStyle(.mono, color: CCColor.textSecondary)
                }
            }
            .padding(CCSpace.space3)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 120)
        .background(CCColor.bgSolid, in: shape)
        .clipShape(shape)
        .overlay { shape.strokeBorder(CCColor.border) }
    }

    private var saved: String {
        switch model.saves {
        case 0: "Not saved yet"
        case 1: "Saved once"
        default: "Saved \(model.saves) times"
        }
    }
}
