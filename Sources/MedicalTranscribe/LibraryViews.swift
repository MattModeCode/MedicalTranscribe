import SwiftUI
import TranscribeCore

/// Folders, in the leading column.
struct FolderList: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        List(selection: $app.place) {
            Label("All Transcripts", systemImage: "tray.full")
                .badge(app.records.count)
                .tag(AppModel.Place.all)
                .dropDestination(for: String.self) { ids, _ in move(ids, to: nil) }
            Section("Folders") {
                ForEach(app.folders) { folder in
                    Label(folder.name, systemImage: "folder")
                        .badge(app.records.count { $0.folder == folder.id })
                        .tag(AppModel.Place.folder(folder.id))
                        .dropDestination(for: String.self) { ids, _ in move(ids, to: folder.id) }
                        .contextMenu {
                            Button("Rename…") { app.rename(.folder(folder.id)) }
                            Button("Delete Folder…", role: .destructive) { app.deletion = .folder(folder) }
                        }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button("New Folder", systemImage: "folder.badge.plus") { app.rename(.newFolder(for: [])) }
                .buttonStyle(.borderless)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
        }
    }

    private func move(_ ids: [String], to folder: Folder.ID?) -> Bool {
        let dragged = Set(ids.compactMap(UUID.init))
        // Dragging one row of a selection takes the whole selection.
        app.move(dragged.isSubset(of: app.selection) ? app.selection : dragged, to: folder)
        return !dragged.isEmpty
    }
}

/// Saved transcripts, in the middle column.
struct RecordList: View {
    @Environment(AppModel.self) private var app
    @AppStorage("showTimestamps") private var timestamps = true
    @AppStorage("showSpeakers") private var speakers = true

    var body: some View {
        @Bindable var app = app
        let visible = app.visible
        List(selection: $app.selection) {
            if let working = app.working {
                VStack(alignment: .leading, spacing: 6) {
                    Text(working.name).font(.headline).lineLimit(1)
                    ProgressView(value: working.progress > 0 ? working.progress : nil).progressViewStyle(.linear)
                }
                .padding(.vertical, 4)
                .selectionDisabled()
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Transcribing \(working.name)")
            }
            ForEach(visible) { record in
                row(record).draggable(record.id.uuidString)
            }
        }
        .contextMenu(forSelectionType: Record.ID.self) { ids in menu(ids) }
        .onDeleteCommand { if !app.selection.isEmpty { app.deletion = .records(app.selection) } }
        .overlay {
            if visible.isEmpty, app.working == nil {
                if app.search.isEmpty {
                    ContentUnavailableView("No Transcripts", systemImage: "doc.text")
                } else {
                    ContentUnavailableView.search(text: app.search)
                }
            }
        }
    }

    private func row(_ record: Record) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(record.title).font(.headline).lineLimit(1)
            Text("\(record.created.formatted(date: .abbreviated, time: .shortened))  \(Transcript.clock(record.transcript.duration, in: record.transcript.duration))")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
            Text(record.transcript.turns.first?.text ?? "No speech found")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private func menu(_ ids: Set<Record.ID>) -> some View {
        if !ids.isEmpty {
            if let id = ids.first, ids.count == 1 { Button("Rename…") { app.rename(.record(id)) } }
            Menu("Move to") {
                Button("No Folder") { app.move(ids, to: nil) }
                ForEach(app.folders) { folder in Button(folder.name) { app.move(ids, to: folder.id) } }
                Divider()
                Button("New Folder…") { app.rename(.newFolder(for: ids)) }
            }
            ForEach(ExportFormat.allCases, id: \.self) { format in
                Button("Export as \(format.name)…") { app.export(ids, as: format, timestamps: timestamps, speakers: speakers) }
            }
            Divider()
            Button("Delete…", role: .destructive) { app.deletion = .records(ids) }
        }
    }
}

/// The naming and delete dialogs, shared by every place that opens them.
struct LibraryDialogs: ViewModifier {
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        @Bindable var app = app
        content
            .alert(namingTitle, isPresented: .init(get: { app.naming != nil }, set: { if !$0 { app.naming = nil } }),
                   presenting: app.naming) { target in
                TextField("Name", text: $app.newName)
                Button("Save") { app.saveName(target) }.keyboardShortcut(.defaultAction)
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog(deletionTitle, isPresented: .init(get: { app.deletion != nil }, set: { if !$0 { app.deletion = nil } }),
                                presenting: app.deletion) { target in
                Button("Delete", role: .destructive) { app.delete(target) }
            } message: { target in
                switch target {
                case .records: Text("This can’t be undone. Your original recording is not affected.")
                case .folder: Text("The transcripts inside are kept in All Transcripts.")
                }
            }
    }

    private var namingTitle: String {
        switch app.naming {
        case .record: "Rename Transcript"
        case .folder: "Rename Folder"
        case .newFolder: "New Folder"
        case .speaker(let speaker, _): "Name for Speaker \(speaker)"
        case nil: ""
        }
    }

    private var deletionTitle: String {
        switch app.deletion {
        case .records(let ids) where ids.count > 1: "Delete \(ids.count) transcripts?"
        case .records(let ids): "Delete “\(app.records.first { ids.contains($0.id) }?.title ?? "")”?"
        case .folder(let folder): "Delete the folder “\(folder.name)”?"
        case nil: ""
        }
    }
}
