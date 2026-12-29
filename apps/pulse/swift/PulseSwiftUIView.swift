#if canImport(SwiftUI)
import SwiftUI

/// First-class SwiftUI view bound directly to Blood Plasma's `@Observable @MainActor PulseBoardStore`.
@available(macOS 14.0, iOS 17.0, visionOS 1.0, *)
public struct PulseBoardView: View {
    @State private var store: PulseBoardStore
    @State private var draftTitle: String = ""
    @State private var urgency: Double = 8
    @State private var impact: Double = 9

    public init(store: PulseBoardStore) {
        _store = State(initialValue: store)
    }

    private var badgePreview: String {
        do {
            return try formatBadge(title: draftTitle, urgency: UInt32(urgency), impact: UInt32(impact))
        } catch let err {
            return "Invalid: \(err)"
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(store.state.boardName).font(.title2.bold())
                Spacer()
                Text("rev \(store.state.revision) · avg \(String(format: "%.1f", store.state.avgLatencyUs)) µs")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }

            HStack {
                TextField("New task title...", text: $draftTitle)
                    .textFieldStyle(.roundedBorder)
                Button("Add") {
                    _ = try? store.addTask(
                        title: draftTitle,
                        urgency: UInt32(urgency),
                        impact: UInt32(impact)
                    )
                    draftTitle = ""
                }
                .buttonStyle(.borderedProminent)
            }

            Text("Blood Live Preview: \(badgePreview)")
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)

            List(store.state.tasks, id: \.id) { task in
                HStack {
                    VStack(alignment: .leading) {
                        Text("#\(task.id) \(task.title)").font(.headline)
                        Text("Priority \(task.priority)\(task.assignee.map { " · \($0)" } ?? "")")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(String(describing: task.status))
                        .font(.caption.bold())
                }
            }
        }
        .padding()
    }
}
#endif
