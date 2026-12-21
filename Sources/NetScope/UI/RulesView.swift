import SwiftUI

// MARK: - Rule Sheet State

private struct RuleEditorPresentation: Identifiable {
    let id = UUID()
    let rule: NetworkRule?
    let isEditingExisting: Bool
}

// MARK: - Rules View

public struct RulesView: View {
    @ObservedObject private var ruleStore: RuleStore
    private let preferredScheme: ColorScheme?
    @State private var editorPresentation: RuleEditorPresentation?

    public init(
        ruleStore: RuleStore = NetScope.shared.ruleStore,
        preferredScheme: ColorScheme? = nil
    ) {
        self.ruleStore = ruleStore
        self.preferredScheme = preferredScheme
    }

    public var body: some View {
        List {
            Section {
                throttleMenuRow
            } header: {
                Text("Network Condition")
            }

            Section {
                if ruleStore.rules.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.title2)
                            .foregroundColor(.secondary)
                        Text("No Active Rules")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.primary)
                        Text("Block, mock, delay, timeout, or rewrite requests on the fly.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                        Button {
                            editorPresentation = RuleEditorPresentation(rule: nil, isEditingExisting: false)
                        } label: {
                            Label("New Rule", systemImage: "plus")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(Color.accentColor)
                                .foregroundColor(.white)
                                .cornerRadius(8)
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                } else {
                    ForEach(ruleStore.rules) { rule in
                        ruleRow(rule)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                editorPresentation = RuleEditorPresentation(rule: rule, isEditingExisting: true)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    ruleStore.delete(id: rule.id)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                    }
                }
            } header: {
                HStack {
                    Text("Rules (\(ruleStore.rules.count))")
                    Spacer()
                    Button {
                        editorPresentation = RuleEditorPresentation(rule: nil, isEditingExisting: false)
                    } label: {
                        Image(systemName: "plus.circle.fill")
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #endif
        .sheet(item: $editorPresentation) { presentation in
            RuleEditorView(
                rule: presentation.rule,
                isEditingExisting: presentation.isEditingExisting,
                ruleStore: ruleStore
            ) {
                editorPresentation = nil
            }
            .preferredColorScheme(preferredScheme)
        }
    }

    private var throttleMenuRow: some View {
        let current = ruleStore.throttleProfile
        let color = throttleColor(current)

        return Menu {
            ForEach(NetworkThrottleProfile.allCases) { profile in
                Button {
                    ruleStore.setThrottleProfile(profile)
                } label: {
                    HStack {
                        Text("\(profile.displayName) — \(profile.subtitle)")
                        if current == profile {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: throttleIcon(current))
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(color)
                    .frame(width: 24)

                VStack(alignment: .leading, spacing: 2) {
                    Text(current.displayName)
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(.primary)
                    Text(current.subtitle)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Spacer()

                HStack(spacing: 4) {
                    Text("Change")
                        .font(.caption.weight(.semibold))
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2)
                }
                .foregroundColor(color)
            }
            .padding(.vertical, 2)
        }
    }

    private func ruleRow(_ rule: NetworkRule) -> some View {
        let color = actionColor(rule.action)

        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(rule.action.badgeTitle)
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(color)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(color.opacity(0.14))
                        .cornerRadius(4)

                    Text(rule.name)
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(rule.isEnabled ? .primary : .secondary)
                        .lineLimit(1)
                }

                Text(rule.matcher.summaryText)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)

                Text(rule.action.summaryText)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Toggle(
                "",
                isOn: Binding(
                    get: { rule.isEnabled },
                    set: { _ in ruleStore.toggle(id: rule.id) }
                )
            )
            .labelsHidden()
        }
        .padding(.vertical, 2)
    }

    private func actionColor(_ action: RuleAction) -> Color {
        switch action {
        case .block:
            return .red
        case .mock:
            return .purple
        case .rewriteRequest, .rewriteResponse:
            return .indigo
        case .delay:
            return .orange
        case .timeout:
            return .red
        }
    }

    private func throttleIcon(_ profile: NetworkThrottleProfile) -> String {
        switch profile {
        case .disabled:
            return "bolt.fill"
        case .lte:
            return "antenna.radiowaves.left.and.right"
        case .wifiSlow:
            return "wifi"
        case .threeG, .edge:
            return "tortoise.fill"
        case .offline:
            return "wifi.slash"
        case .timeout:
            return "clock.badge.exclamationmark"
        }
    }

    private func throttleColor(_ profile: NetworkThrottleProfile) -> Color {
        switch profile {
        case .disabled:
            return .green
        case .lte, .wifiSlow:
            return .blue
        case .threeG, .edge:
            return .orange
        case .offline, .timeout:
            return .red
        }
    }
}
