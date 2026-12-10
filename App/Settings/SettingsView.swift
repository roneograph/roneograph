import ScannerKit
import ScannerModels
import SwiftUI

struct SettingsView: View {
    let app: AppModel
    @Bindable var settings: SettingsStore
    @State private var sentScansSize: Int?
    @State private var confirmingDeletion = false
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
                    LabeledContent("Sent Scans") {
                        if let sentScansSize, !app.isDeletingSentScans {
                            Text(Int64(sentScansSize).formatted(.byteCount(style: .file)))
                        } else {
                            ProgressView()
                        }
                    }
                    if app.isDeletingSentScans {
                        LabeledContent("Deleting Sent Scans…") { ProgressView() }
                            .foregroundStyle(.secondary)
                    } else {
                        Button("Delete Sent Scans…", role: .destructive) { confirmingDeletion = true }
                            .disabled(sentScansSize == 0)
                    }
                } header: {
                    Text("Storage")
                } footer: {
                    Text("Sent scans leave this iPhone a day after they were sent; scans not sent yet stay until you delete them.")
                }
                .confirmationDialog("Delete the sent scans?", isPresented: $confirmingDeletion, titleVisibility: .visible) {
                    Button("Delete Sent Scans", role: .destructive) {
                        Task { await app.deleteSentScans() }
                    }
                } message: {
                    Text("Their photos and PDFs are deleted from this iPhone now, instead of a day after they were sent.")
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
            .task(id: app.isDeletingSentScans) { await measureSentScans() }
        }
    }

    private func measureSentScans() async {
        guard !app.isDeletingSentScans else { return }
        let store = app.store, scans = app.sentScans
        sentScansSize = await Task.detached { store.size(of: scans) }.value
    }
}
