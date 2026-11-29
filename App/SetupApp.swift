// The app's window: model status, folder grants, and Zed setup.

import AppKit
import FMAgent
import SwiftUI
import UniformTypeIdentifiers

struct SetupApp: App {
    var body: some Scene {
        Window("Foundation Models ACP", id: "setup") {
            SetupView()
        }
        .windowResizability(.contentSize)
    }
}

struct SetupView: View {
    @State private var status: ModelStatus?
    @State private var folders = FolderGrants.folders
    @State private var isImporting = false
    @State private var grantError: String?

    var body: some View {
        Form {
            Section {
                if let status {
                    modelRow("Private Cloud Compute", problem: status.pccProblem)
                    Label(status.quota, systemImage: status.quotaIsWarning ? "gauge.with.dots.needle.100percent" : "gauge.with.dots.needle.33percent")
                        .foregroundStyle(status.quotaIsWarning ? .orange : .secondary)
                    modelRow("On-Device", problem: status.onDeviceProblem)
                } else {
                    ProgressView().controlSize(.small)
                }
            } header: {
                Text("Models")
            } footer: {
                Text("Choose the model for each thread with the Model picker in Zed's agent panel.")
                    .foregroundStyle(.secondary)
            }

            Section {
                if folders.isEmpty {
                    Text("No folders yet.").foregroundStyle(.secondary)
                }
                ForEach(folders, id: \.self) { folder in
                    HStack {
                        Label(folder.path(percentEncoded: false), systemImage: "folder")
                            .truncationMode(.middle)
                            .lineLimit(1)
                        Spacer()
                        Button("Remove", systemImage: "minus.circle") {
                            FolderGrants.remove(folder)
                            folders = FolderGrants.folders
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                    }
                }
                Button("Add Folder…") { isImporting = true }
            } header: {
                Text("Folder Access")
            } footer: {
                Text(
                    "Foundation Models ACP can list and search projects inside these folders. Grant a parent folder, such as ~/Developer, to cover every project in it. Reading and editing files works everywhere, through Zed."
                )
                .foregroundStyle(.secondary)
            }

            Section {
                Text("In Zed's agent panel, add the Foundation Models agent from the ACP Registry, then start a new Foundation Models thread.")
                DisclosureGroup("Set Up by Hand") {
                    Text(Self.zedSettings)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                    Button("Copy Settings") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(Self.zedSettings, forType: .string)
                    }
                }
            } header: {
                Text("Zed")
            } footer: {
                Text("To set it up by hand, add these settings to Zed's settings.json (Zed › Settings › Open Settings) instead.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.folder], allowsMultipleSelection: true) { result in
            do {
                for folder in try result.get() {
                    try FolderGrants.add(folder)
                }
            } catch {
                grantError = error.localizedDescription
            }
            folders = FolderGrants.folders
        }
        .alert("Couldn't add the folder", isPresented: .constant(grantError != nil)) {
            Button("OK") { grantError = nil }
        } message: {
            Text(grantError ?? "")
        }
        .task {
            // Availability and quota change outside the app (Settings, usage), so keep checking.
            while !Task.isCancelled {
                status = ModelStatus.current()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    @ViewBuilder
    private func modelRow(_ name: String, problem: String?) -> some View {
        LabeledContent(name) {
            if problem == nil {
                Label("Ready", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Label("Unavailable", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        }
        if let problem {
            Text(problem)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private static let zedSettings = """
        "agent_servers": {
          "Foundation Models": {
            "type": "custom",
            "command": "\(Bundle.main.executablePath ?? "/Applications/Foundation Models ACP.app/Contents/MacOS/fm-acp")",
            "args": ["--acp"],
            "env": {}
          }
        }
        """
}
