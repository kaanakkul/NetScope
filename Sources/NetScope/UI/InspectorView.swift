import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - Display Mode

private enum InspectorMode: String, CaseIterable, Identifiable {
    case requests = "Requests"
    case endpoints = "Endpoints"
    case rules = "Rules"

    var id: String { rawValue }
}

private struct InspectorRuleSheet: Identifiable {
    let id = UUID()
    let rule: NetworkRule
}

// MARK: - Inspector View

public struct InspectorView: View {
    @ObservedObject private var store: NetworkTransactionStore
    @ObservedObject private var ruleStore: RuleStore
    private let onDismiss: (() -> Void)?

    @State private var mode: InspectorMode = .requests
    @State private var searchText = ""
    @State private var selectedMethod: MethodFilter = .all
    @State private var selectedStatus: StatusFilter = .all
    @State private var activeRuleSheet: InspectorRuleSheet?
    @State private var toastMessage: String?

    public init(
        store: NetworkTransactionStore = NetScope.shared.store,
        ruleStore: RuleStore = NetScope.shared.ruleStore,
        onDismiss: (() -> Void)? = nil
    ) {
        self.store = store
        self.ruleStore = ruleStore
        self.onDismiss = onDismiss
    }

    private var filteredTransactions: [NetworkTransaction] {
        NetworkTransactionStore.filter(
            store.transactions,
            searchText: searchText,
            method: selectedMethod,
            status: selectedStatus
        )
    }

    private var endpointGroups: [EndpointGroup] {
        EndpointNormalizer.group(filteredTransactions)
    }

    private var activeRulesCount: Int {
        ruleStore.rules.reduce(0) { $0 + ($1.isEnabled ? 1 : 0) }
    }

    private var activeRulesSummaryText: String {
        if ruleStore.throttleProfile.isActive && activeRulesCount > 0 {
            return "\(activeRulesCount) rules · \(ruleStore.throttleProfile.displayName)"
        }
        if ruleStore.throttleProfile.isActive {
            return ruleStore.throttleProfile.displayName
        }
        return "\(activeRulesCount) rules"
    }

    public var body: some View {
        if #available(iOS 16.0, macOS 13.0, *) {
            NavigationStack {
                inspectorBody
            }
        } else {
            #if os(iOS)
            NavigationView {
                inspectorBody
            }
            .navigationViewStyle(.stack)
            #else
            NavigationView {
                inspectorBody
            }
            #endif
        }
    }

    private var inspectorBody: some View {
        VStack(spacing: 0) {
            Picker("View Mode", selection: $mode) {
                ForEach(InspectorMode.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 8)

            if let toastMessage {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                    Text(toastMessage)
                        .font(.caption.weight(.semibold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.green)
                .cornerRadius(16)
                .padding(.bottom, 8)
            }

            if mode == .requests {
                liveStatusStrip
                filterBar
            } else if mode == .endpoints {
                filterBar
            }

            content
        }
        .navigationTitle("NetScope")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .searchable(text: $searchText, prompt: "URL, method, status")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if let onDismiss {
                    Button("Close", action: onDismiss)
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    if mode == .rules {
                        ruleStore.deleteAll()
                        ruleStore.setThrottleProfile(.disabled)
                    } else {
                        store.clear()
                    }
                } label: {
                    Image(systemName: "trash")
                }
                .disabled(mode == .rules ? (ruleStore.rules.isEmpty && !ruleStore.throttleProfile.isActive) : store.transactions.isEmpty)
            }
        }
        .sheet(item: $activeRuleSheet) { sheet in
            RuleEditorView(
                rule: sheet.rule,
                isEditingExisting: false,
                ruleStore: ruleStore
            ) {
                activeRuleSheet = nil
            }
        }
    }

    private var liveStatusStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                statusStripPill(
                    title: "\(store.totalRequestCount) total",
                    icon: "arrow.up.arrow.down",
                    color: .secondary
                ) {
                    selectedStatus = .all
                    selectedMethod = .all
                }

                if store.activeRequestCount > 0 {
                    statusStripPill(
                        title: "\(store.activeRequestCount) live",
                        icon: "dot.radiowaves.left.and.right",
                        color: .blue
                    ) {}
                }

                if store.errorRequestCount > 0 {
                    statusStripPill(
                        title: "\(store.errorRequestCount) errors",
                        icon: "exclamationmark.triangle.fill",
                        color: .red
                    ) {
                        selectedStatus = selectedStatus == .failed ? .all : .failed
                    }
                }

                if activeRulesCount > 0 || ruleStore.throttleProfile.isActive {
                    statusStripPill(
                        title: activeRulesSummaryText,
                        icon: "slider.horizontal.3",
                        color: ruleStore.throttleProfile == .offline || ruleStore.throttleProfile == .timeout ? .red : .purple
                    ) {
                        mode = .rules
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 6)
        }
    }

    private func statusStripPill(
        title: String,
        icon: String,
        color: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.caption2)
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
            }
            .foregroundColor(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.12))
            .cornerRadius(8)
        }
        .buttonStyle(.plain)
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(MethodFilter.allCases) { method in
                        Button {
                            selectedMethod = method
                        } label: {
                            HStack {
                                Text(method.rawValue)
                                if selectedMethod == method {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(selectedMethod == .all ? "Method" : selectedMethod.rawValue)
                            .font(.caption.weight(.semibold))
                        Image(systemName: "chevron.down")
                            .font(.caption2)
                    }
                    .foregroundColor(selectedMethod == .all ? .primary : .white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(selectedMethod == .all ? Color.secondary.opacity(0.15) : Color.accentColor)
                    .cornerRadius(8)
                }

                Divider()
                    .frame(height: 18)

                ForEach(StatusFilter.allCases) { status in
                    filterChip(
                        title: status.rawValue,
                        isSelected: selectedStatus == status
                    ) {
                        selectedStatus = status
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    private func filterChip(
        title: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(isSelected ? .semibold : .regular))
                .foregroundColor(isSelected ? .white : .primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(isSelected ? Color.accentColor : Color.secondary.opacity(0.15))
                .cornerRadius(8)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var content: some View {
        switch mode {
        case .rules:
            RulesView(ruleStore: ruleStore)

        case .requests:
            if filteredTransactions.isEmpty {
                emptyState
            } else {
                List(filteredTransactions) { transaction in
                    NavigationLink {
                        TransactionDetailView(transaction: transaction, ruleStore: ruleStore)
                    } label: {
                        TransactionRowView(transaction: transaction)
                    }
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        Button {
                            let curl = CURLBuilder.build(
                                from: transaction,
                                redactedHeaders: NetScope.shared.configuration.redactedHeaderNames
                            )
                            copyToClipboard(curl, label: "cURL copied")
                        } label: {
                            Label("cURL", systemImage: "terminal")
                        }
                        .tint(.blue)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button {
                            activeRuleSheet = InspectorRuleSheet(rule: NetworkRule.blockFrom(transaction: transaction))
                        } label: {
                            Label("Block", systemImage: "hand.raised.fill")
                        }
                        .tint(.red)

                        Button {
                            activeRuleSheet = InspectorRuleSheet(rule: NetworkRule.mockFrom(transaction: transaction))
                        } label: {
                            Label("Mock", systemImage: "sparkles")
                        }
                        .tint(.purple)
                    }
                }
                .listStyle(.plain)
            }

        case .endpoints:
            if filteredTransactions.isEmpty {
                emptyState
            } else {
                List(endpointGroups) { group in
                    NavigationLink {
                        EndpointGroupTransactionsView(group: group, ruleStore: ruleStore)
                    } label: {
                        endpointGroupRow(group)
                    }
                }
                .listStyle(.plain)
            }
        }
    }

    private func endpointGroupRow(_ group: EndpointGroup) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(group.normalizedPath)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.primary)
                    .lineLimit(2)

                Spacer()

                Text("\(group.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.15))
                    .cornerRadius(6)
                    .monospacedDigit()
            }

            HStack(spacing: 8) {
                if !group.host.isEmpty {
                    Text(group.host)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }

                if group.failureCount > 0 {
                    Text("\(group.failureCount) failed")
                        .font(.caption.weight(.medium))
                        .foregroundColor(.red)
                }

                Spacer()

                if let average = group.averageDuration {
                    Text("avg \(TimingMetrics.format(average))")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.largeTitle)
                .foregroundColor(.secondary)
            Text(store.transactions.isEmpty ? "No Network Requests Yet" : "No Matching Requests")
                .font(.headline)
                .foregroundColor(.primary)
            Text(store.transactions.isEmpty ? "Requests captured by NetScope will appear here." : "Try adjusting your search or filter criteria.")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func copyToClipboard(_ text: String, label: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif

        toastMessage = label
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            if toastMessage == label {
                toastMessage = nil
            }
        }
    }
}

// MARK: - Group Detail List

private struct EndpointGroupTransactionsView: View {
    let group: EndpointGroup
    let ruleStore: RuleStore

    var body: some View {
        List(group.transactions) { transaction in
            NavigationLink {
                TransactionDetailView(transaction: transaction, ruleStore: ruleStore)
            } label: {
                TransactionRowView(transaction: transaction)
            }
        }
        .listStyle(.plain)
        .navigationTitle(group.normalizedPath)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}
