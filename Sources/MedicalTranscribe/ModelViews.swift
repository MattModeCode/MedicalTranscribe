import SwiftUI
import TranscribeCore

struct SetupView: View {
    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                Text("Download a model to start").font(.title2.weight(.semibold))
                Text("It runs on this Mac, so recordings never leave it. You only need the internet for this step.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.top, 28)
            .padding(.horizontal, 24)
            ModelList()
        }
        .frame(maxWidth: 600)
    }
}

/// Used for first-run setup and in Settings.
struct ModelList: View {
    var body: some View {
        Form {
            Section {
                ForEach(SpeechModel.speech) { ModelRow(model: $0, isRecommended: $0.id == SpeechModel.speech[0].id) }
            } header: {
                Text("Speech")
            } footer: {
                Text("Recommended for this Mac: \(Self.chip).")
            }
            Section("Speakers") { ModelRow(model: .speakers, isRecommended: false) }
        }
        .formStyle(.grouped)
    }

    private static let chip: String = {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var name = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("machdep.cpu.brand_string", &name, &size, nil, 0)
        let memory = Int64(ProcessInfo.processInfo.physicalMemory).formatted(.byteCount(style: .memory))
        return "\(String(cString: name)), \(memory) memory"
    }()
}

private struct ModelRow: View {
    @Environment(AppModel.self) private var app
    let model: SpeechModel
    let isRecommended: Bool
    @State private var confirmsDelete = false

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(model.name).fontWeight(.medium)
                    if isRecommended {
                        Text("Recommended")
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(.tint.opacity(0.15), in: .capsule)
                    }
                }
                Text(model.summary).font(.callout).foregroundStyle(.secondary)
                Link(destination: model.licenseURL) {
                    Text(model.credit).font(.caption).multilineTextAlignment(.leading)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            action.frame(minWidth: 120, alignment: .trailing)
        }
        .padding(.vertical, 4)
        .confirmationDialog("Delete \(model.name)?", isPresented: $confirmsDelete) {
            Button("Delete", role: .destructive) { app.delete(model) }
        } message: { Text("You can download it again later.") }
    }

    @ViewBuilder private var action: some View {
        switch app.installs[model.id] {
        case .downloading(let progress):
            HStack(spacing: 8) {
                ProgressView(value: progress).frame(width: 90)
                    .accessibilityLabel("Downloading \(model.name)")
                Button("Cancel", systemImage: "xmark.circle.fill") { app.cancelDownload(model) }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                    .help("Cancel download")
            }
        case .optimizing:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Optimizing").font(.callout).foregroundStyle(.secondary)
            }
        case nil where app.installed.contains(model.id):
            HStack(spacing: 10) {
                Label("Installed", systemImage: "checkmark.circle.fill").font(.callout).foregroundStyle(.secondary)
                Button("Delete", systemImage: "trash") { confirmsDelete = true }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                    .help("Delete \(model.name)")
                    .disabled(app.working != nil)
            }
        case nil:
            let button = Button("Get \(model.downloadSize.formatted(.byteCount(style: .file)))") { app.download(model) }
                .accessibilityLabel("Download \(model.name)")
            if isRecommended { button.buttonStyle(.borderedProminent) } else { button.buttonStyle(.bordered) }
        }
    }
}
