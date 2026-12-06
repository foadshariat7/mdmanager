import SwiftUI
import MarkVaultCore

/// Every `- [ ]` task in the vault, grouped by when it is due.
struct TaskHub: View {
    @Bindable var store: LibraryStore
    @State private var filter = Filter.open
    @State private var query = ""

    private enum Filter: String, CaseIterable {
        case open, done, all
        var title: String {
            switch self {
            case .open: String(localized: "taskFilter.open", defaultValue: "Open", comment: "Task filter: tasks not done yet")
            case .done: String(localized: "taskFilter.done", defaultValue: "Done", comment: "Task filter: finished tasks")
            case .all: String(localized: "taskFilter.all", defaultValue: "All", comment: "Task filter: every task")
            }
        }
    }

    private struct Group: Identifiable {
        let id: String
        let title: String
        let tint: Color
        let tasks: [TaskItem]
    }

    private var groups: [Group] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let weekEnd = calendar.date(byAdding: .day, value: 7, to: today) ?? today
        let tasks = store.allTasks.filter { task in
            switch filter {
            case .open: if task.done { return false }
            case .done: if !task.done { return false }
            case .all: break
            }
            return query.isEmpty || SearchNormalizer.normalize(task.text).contains(SearchNormalizer.normalize(query))
        }
        func sorted(_ items: [TaskItem]) -> [TaskItem] {
            items.sorted {
                if $0.highPriority != $1.highPriority { return $0.highPriority }
                if $0.due != $1.due { return ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
                return ($0.url.path, $0.line) < ($1.url.path, $1.line)
            }
        }
        if filter == .done { return [Group(id: "done", title: String(localized: "Done"), tint: .secondary, tasks: sorted(tasks))] }
        let open = tasks.filter { !$0.done }
        let result = [
            Group(id: "overdue", title: String(localized: "Overdue"), tint: .red,
                  tasks: sorted(open.filter { ($0.due ?? .distantFuture) < today })),
            Group(id: "today", title: String(localized: "Today"), tint: VaultStyle.accent,
                  tasks: sorted(open.filter { $0.due.map { calendar.isDate($0, inSameDayAs: today) } ?? false })),
            Group(id: "week", title: String(localized: "Next 7 days"), tint: .orange,
                  tasks: sorted(open.filter { task in
                      task.due.map { $0 > today && $0 < weekEnd && !calendar.isDate($0, inSameDayAs: today) } ?? false
                  })),
            Group(id: "later", title: String(localized: "Later"), tint: .secondary,
                  tasks: sorted(open.filter { ($0.due ?? .distantPast) >= weekEnd })),
            Group(id: "someday", title: String(localized: "No date"), tint: .secondary,
                  tasks: sorted(open.filter { $0.due == nil })),
            Group(id: "done", title: String(localized: "Done"), tint: .secondary, tasks: sorted(tasks.filter(\.done)))
        ]
        return result.filter { !$0.tasks.isEmpty }
    }

    var body: some View {
        let groups = groups
        let openCount = store.allTasks.filter { !$0.done }.count
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Tasks").font(.system(size: UIScale.shared.scaled(22), weight: .semibold, design: .rounded))
                Text(openCount == 1 ? "1 open task across your vault" : "\(openCount) open tasks across your vault")
                    .font(.system(size: UIScale.shared.scaled(10))).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20).padding(.top, 27).padding(.bottom, 16)

            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(.tertiary)
                TextField("Filter tasks", text: $query).textFieldStyle(.plain).font(.system(size: UIScale.shared.scaled(12)))
            }
            .padding(9).background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 7))
            .padding(.horizontal, 18)

            Picker("Show", selection: $filter) {
                ForEach(Filter.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().padding(.horizontal, 18).padding(.vertical, 12)
            Divider().opacity(0.5)

            if groups.isEmpty {
                ContentUnavailableView {
                    Label(filter == .done ? "Nothing finished yet" : "All clear", systemImage: "checkmark.circle")
                } description: {
                    Text("Write “- [ ] something” in any note. Add 📅 2026-11-20, due:2026-11-20, or @2026-11-20 for a due date, and !! for high priority.")
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                        ForEach(groups) { group in
                            Section {
                                ForEach(group.tasks) { task in
                                    TaskRow(task: task, note: task.url.deletingPathExtension().lastPathComponent,
                                            toggle: { store.toggleTask(task) },
                                            open: { Task { await store.open(task.url, line: task.line) } })
                                }
                            } header: {
                                HStack {
                                    Text(group.title.uppercased()).tracking(1)
                                    Text("\(group.tasks.count)").foregroundStyle(.tertiary)
                                    Spacer()
                                }
                                .font(.system(size: UIScale.shared.scaled(9), weight: .semibold)).foregroundStyle(group.tint)
                                .padding(.horizontal, 20).padding(.vertical, 8)
                                .background(Color(nsColor: .controlBackgroundColor))
                            }
                        }
                    }.padding(.bottom, 12)
                }
            }
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }
}

private struct TaskRow: View {
    let task: TaskItem
    let note: String
    let toggle: () -> Void
    let open: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Button(action: toggle) {
                Image(systemName: task.done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: UIScale.shared.scaled(15)))
                    .foregroundStyle(task.done ? VaultStyle.accent : .secondary)
            }
            .buttonStyle(.plain)
            .help(task.done ? "Mark as not done" : "Mark as done")
            .accessibilityLabel(Text(task.text.isEmpty ? String(localized: "Untitled task") : task.text))
            .accessibilityValue(task.done ? Text("Completed task") : Text("Open task"))
            .accessibilityHint(task.done ? Text("Mark as not done") : Text("Mark as done"))

            Button(action: open) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        if task.highPriority { Image(systemName: "exclamationmark.2")
                                .font(.system(size: UIScale.shared.scaled(9), weight: .bold)).foregroundStyle(.red) }
                        Text(task.text.isEmpty ? String(localized: "Untitled task") : task.text)
                            .font(.system(size: UIScale.shared.scaled(12)))
                            .strikethrough(task.done)
                            .foregroundStyle(task.done ? .secondary : .primary)
                            .multilineTextAlignment(.leading)
                    }
                    HStack(spacing: 6) {
                        Label(note, systemImage: "doc.text").lineLimit(1)
                        if let due = task.due {
                            Label(due.formatted(.relative(presentation: .named, unitsStyle: .abbreviated)), systemImage: "calendar")
                                .foregroundStyle(due < Calendar.current.startOfDay(for: .now) && !task.done ? .red : .secondary)
                                .help(due.formatted(date: .complete, time: .omitted))
                        }
                    }
                    .font(.system(size: UIScale.shared.scaled(9.5))).foregroundStyle(.secondary).labelStyle(.titleAndIcon)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }.buttonStyle(.plain).help("Open in note")
        }
        .padding(.leading, 20 + CGFloat(min(task.indent, 8)) * 3).padding(.trailing, 16).padding(.vertical, 9)
    }
}
