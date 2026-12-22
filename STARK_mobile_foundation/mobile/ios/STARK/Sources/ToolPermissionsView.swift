import SwiftUI

struct ToolPermissionsView: View {
    var body: some View {
        NavigationStack {
            List {
                Section("Available capabilities") {
                    ForEach(STARKToolCapability.allCases) { capability in
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: capability.isEnabledInThisBuild ? "checkmark.shield" : "lock")
                                .foregroundStyle(capability.isEnabledInThisBuild ? .green : .secondary)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(capability.title)
                                    .font(.body.weight(.medium))
                                Text(capability.isEnabledInThisBuild ? "Available after user approval" : "Not enabled in this build")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 3)
                    }
                }

                Section("Safety model") {
                    Text("STARK does not execute actions because a model suggested them. A reviewed tool must be enabled first, and each consequential action must receive a short-lived, single-use approval from an explicit user interaction.")
                    Text("Voice input is a separate, user-started feature. It requests microphone and speech permissions only after you tap the microphone button and requires on-device recognition support. No device automation, screen capture, or external data sharing is enabled in this build.")
                }
            }
            .navigationTitle("Tool permissions")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
