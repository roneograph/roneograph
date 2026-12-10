import ScannerKit
import ScannerModels
import SwiftUI

struct SettingsView: View {
    let app: AppModel
    @Bindable var settings: SettingsStore
    @State private var scansSize: Int?
    @State private var deletingScans = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                OwnersSection(app: app, settings: settings)

                Section {
                    NavigationLink("Document Types") { DocumentTypesView(settings: settings) }
                } header: {
                    Text("Advanced")
                }

                Section {
                    NavigationLink {
                        IssuersView(settings: settings)
                    } label: {
                        LabeledContent {
                            Text("\(settings.value.learnedIssuers.count)")
                        } label: {
                            Label { Text("Issuers") } icon: { RememberedMark().accessibilityHidden(true) }
                        }
                    }
                } header: {
                    Text("Memory")
                } footer: {
                    Text("Corrections are reused for the next documents from the same issuer. Nothing leaves this iPhone.")
                }

                Section {
                    LabeledContent("Scans") {
                        if let scansSize {
                            Text(Int64(scansSize).formatted(.byteCount(style: .file)))
                        } else {
                            ProgressView()
                        }
                    }
                    Button("Delete All Scans…", role: .destructive) { deletingScans = true }
                        .disabled(scansSize == 0)
                } header: {
                    Text("Storage")
                }
                .confirmationDialog("Delete all scans?", isPresented: $deletingScans, titleVisibility: .visible) {
                    Button("Delete All Scans", role: .destructive) {
                        app.deleteAllScans()
                        measureScans()
                    }
                } message: {
                    Text(app.deleteAllScansWarning)
                }

                Section {
                    NavigationLink {
                        AboutView()
                    } label: {
                        LabeledContent {
                            Text(AppVersion.marketing)
                        } label: {
                            HStack(spacing: 12) {
                                AppIcon(size: 30).accessibilityHidden(true)
                                Text("About Roneograph")
                            }
                        }
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
            .task { measureScans() }
        }
    }

    private func measureScans() {
        let store = app.store
        Task {
            scansSize = await Task.detached { store.size() }.value
        }
    }
}
