import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - Tab & Appearance

private enum InspectorTab: Hashable {
    case requests
    case endpoints
    case rules
}

private enum InspectorAppearance: String {
    case dark
    case light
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
    private let onAppearanceChange: ((ColorScheme) -> Void)?

    @AppStorage("com.netscope.appearance") private var appearanceRaw: String = InspectorAppearance.dark.rawValue
    @State private var selectedTab: InspectorTab = .requests
    @State private var searchText = ""
    @State private var selectedMethod: MethodFilter = .all
    @State private var selectedStatus: StatusFilter = .all
    @State private var activeRuleSheet: InspectorRuleSheet?
    @State private var toastMessage: String?
    @State private var isClearRulesConfirmationPresented = false
    @State private var filteredTransactions: [NetworkTransaction] = []
    @State private var endpointGroups: [EndpointGroup] = []

    public init(
        store: NetworkTransactionStore = NetScope.shared.store,
        ruleStore: RuleStore = NetScope.shared.ruleStore,
        onDismiss: (() -> Void)? = nil,
        onAppearanceChange: ((ColorScheme) -> Void)? = nil
    ) {
        self.store = store
        self.ruleStore = ruleStore
        self.onDismiss = onDismiss
        self.onAppearanceChange = onAppearanceChange
    }

    private var currentScheme: ColorScheme {
        appearanceRaw == InspectorAppearance.light.rawValue ? .light : .dark
    }

    private func refreshFilteredTransactions(from source: [NetworkTransaction]) {
        let filtered = NetworkTransactionStore.filter(
            source,
            searchText: searchText,
            method: selectedMethod,
            status: selectedStatus
        )
        filteredTransactions = filtered
        endpointGroups = EndpointNormalizer.group(filtered)
    }

    private var activeRulesCount: Int {
        ruleStore.rules.reduce(0) { $0 + ($1.isEnabled ? 1 : 0) }
    }

    private var activeRulesBadgeCount: Int {
        activeRulesCount + (ruleStore.throttleProfile.isActive ? 1 : 0)
    }

    private var hasActiveOverrides: Bool {
        activeRulesBadgeCount > 0
    }

    private var hasGranularFilter: Bool {
        if selectedMethod != .all {
            return true
        }
        switch selectedStatus {
        case .all, .errors, .mocked:
            return false
        case .success, .redirect, .clientError, .serverError, .failed:
            return true
        }
    }

    private var activeOverridesText: String {
        if ruleStore.throttleProfile.isActive && activeRulesCount > 0 {
            return "\(ruleStore.throttleProfile.displayName) · \(activeRulesCount) rules active"
        }
        if ruleStore.throttleProfile.isActive {
            return "\(ruleStore.throttleProfile.displayName) active"
        }
        return activeRulesCount == 1 ? "1 rule active" : "\(activeRulesCount) rules active"
    }

    private var activeOverridesColor: Color {
        if ruleStore.throttleProfile == .offline || ruleStore.throttleProfile == .timeout {
            return .red
        }
        return .purple
    }

    public var body: some View {
        TabView(selection: $selectedTab) {
            navigationContainer {
                requestsTabContent
            }
            .tabItem {
                Label("Requests", systemImage: "arrow.up.arrow.down.circle")
            }
            .tag(InspectorTab.requests)

            navigationContainer {
                endpointsTabContent
            }
            .tabItem {
                Label("Endpoints", systemImage: "square.stack.3d.up")
            }
            .tag(InspectorTab.endpoints)

            navigationContainer {
                rulesTabContent
            }
            .tabItem {
                Label("Rules", systemImage: "slider.horizontal.3")
            }
            .badge(activeRulesBadgeCount)
            .tag(InspectorTab.rules)
        }
        .preferredColorScheme(currentScheme)
        .onAppear {
            onAppearanceChange?(currentScheme)
        }
        .onReceive(store.$transactions) { transactions in
            refreshFilteredTransactions(from: transactions)
        }
        .onChange(of: searchText) { _ in
            refreshFilteredTransactions(from: store.transactions)
        }
        .onChange(of: selectedMethod) { _ in
            refreshFilteredTransactions(from: store.transactions)
        }
        .onChange(of: selectedStatus) { _ in
            refreshFilteredTransactions(from: store.transactions)
        }
        .sheet(item: $activeRuleSheet) { sheet in
            RuleEditorView(
                rule: sheet.rule,
                isEditingExisting: false,
                ruleStore: ruleStore
            ) {
                activeRuleSheet = nil
            }
            .preferredColorScheme(currentScheme)
        }
    }

    @ViewBuilder
    private func navigationContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        if #available(iOS 16.0, macOS 13.0, *) {
            NavigationStack {
                content()
            }
        } else {
            #if os(iOS)
            NavigationView {
                content()
            }
            .navigationViewStyle(.stack)
            #else
            NavigationView {
                content()
            }
            #endif
        }
    }

    private var requestsTabContent: some View {
        VStack(spacing: 0) {
            if hasActiveOverrides {
                activeOverrideBanner
            }

            filterBar

            if filteredTransactions.isEmpty {
                emptyState
            } else {
                List {
                    Section(header: requestsSummaryHeader) {
                        ForEach(filteredTransactions) { transaction in
                            NavigationLink {
                                TransactionDetailView(
                                    transaction: transaction,
                                    store: store,
                                    ruleStore: ruleStore,
                                    preferredScheme: currentScheme
                                )
                            } label: {
                                TransactionRowView(transaction: transaction)
                            }
                            .listRowInsets(EdgeInsets(top: 4, leading: 14, bottom: 4, trailing: 14))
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

                                if transaction.state != .pending {
                                    Button {
                                        activeRuleSheet = InspectorRuleSheet(rule: NetworkRule.mockFrom(transaction: transaction))
                                    } label: {
                                        Label("Mock", systemImage: "sparkles")
                                    }
                                    .tint(.purple)
                                }
                            }
                        }
                    }
                }
                #if os(iOS)
                .listStyle(.insetGrouped)
                #endif
            }
        }
        .background(NetScopeTheme.groupedBackground.ignoresSafeArea())
        .navigationTitle("Requests")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .searchable(text: $searchText, prompt: "URL, method, status")
        .toolbar {
            inspectorToolbar(clearLabel: "Clear Requests", isClearDisabled: store.transactions.isEmpty) {
                store.clear()
            }
        }
        .netScopeToast($toastMessage)
    }

    private var endpointsTabContent: some View {
        VStack(spacing: 0) {
            filterBar

            if filteredTransactions.isEmpty {
                emptyState
            } else {
                List {
                    Section("Endpoints (\(endpointGroups.count))") {
                        ForEach(endpointGroups) { group in
                            NavigationLink {
                                EndpointGroupTransactionsView(
                                    group: group,
                                    store: store,
                                    ruleStore: ruleStore,
                                    preferredScheme: currentScheme
                                )
                            } label: {
                                endpointGroupRow(group)
                            }
                            .listRowInsets(EdgeInsets(top: 4, leading: 14, bottom: 4, trailing: 14))
                        }
                    }
                }
                #if os(iOS)
                .listStyle(.insetGrouped)
                #endif
            }
        }
        .background(NetScopeTheme.groupedBackground.ignoresSafeArea())
        .navigationTitle("Endpoints")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .searchable(text: $searchText, prompt: "URL, method, status")
        .toolbar {
            inspectorToolbar(clearLabel: "Clear Requests", isClearDisabled: store.transactions.isEmpty) {
                store.clear()
            }
        }
        .netScopeToast($toastMessage)
    }

    private var rulesTabContent: some View {
        RulesView(ruleStore: ruleStore, preferredScheme: currentScheme)
            .navigationTitle("Rules")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                inspectorToolbar(
                    clearLabel: "Delete All Rules",
                    isClearDisabled: ruleStore.rules.isEmpty && !ruleStore.throttleProfile.isActive
                ) {
                    isClearRulesConfirmationPresented = true
                }
            }
            .confirmationDialog(
                "Delete all rules?",
                isPresented: $isClearRulesConfirmationPresented,
                titleVisibility: .visible
            ) {
                Button("Delete All", role: .destructive) {
                    ruleStore.deleteAll()
                    ruleStore.setThrottleProfile(.disabled)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("All rules will be removed and the network condition will be reset to Normal.")
            }
    }

    @ToolbarContentBuilder
    private func inspectorToolbar(
        clearLabel: String,
        isClearDisabled: Bool,
        clearAction: @escaping () -> Void
    ) -> some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            if let onDismiss {
                Button("Close", action: onDismiss)
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            appearanceToggleButton
            Button(action: clearAction) {
                Label(clearLabel, systemImage: "trash")
            }
            .disabled(isClearDisabled)
        }
    }

    private var appearanceToggleButton: some View {
        Button {
            let next: InspectorAppearance = currentScheme == .dark ? .light : .dark
            appearanceRaw = next.rawValue
            onAppearanceChange?(next == .dark ? .dark : .light)
        } label: {
            Label(
                currentScheme == .dark ? "Light Appearance" : "Dark Appearance",
                systemImage: currentScheme == .dark ? "sun.max" : "moon"
            )
        }
    }

    private var activeOverrideBanner: some View {
        Button {
            selectedTab = .rules
        } label: {
            HStack(spacing: 8) {
                Image(systemName: ruleStore.throttleProfile == .offline ? "wifi.slash" : "slider.horizontal.3")
                    .font(.caption.weight(.semibold))
                Text(activeOverridesText)
                    .font(.caption.weight(.semibold))
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
            }
            .foregroundColor(activeOverridesColor)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(activeOverridesColor.opacity(0.08))
            .cornerRadius(8)
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .buttonStyle(.plain)
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            filterChip(title: "All", isSelected: selectedStatus == .all) {
                selectedStatus = .all
            }
            filterChip(
                title: "Errors",
                count: store.errorRequestCount,
                countColor: .red,
                isSelected: selectedStatus == .errors
            ) {
                selectedStatus = selectedStatus == .errors ? .all : .errors
            }
            filterChip(
                title: "Mocked",
                isSelected: selectedStatus == .mocked
            ) {
                selectedStatus = selectedStatus == .mocked ? .all : .mocked
            }

            Spacer(minLength: 4)

            Menu {
                Section("Method") {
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
                }

                Section("Status") {
                    ForEach(StatusFilter.allCases) { status in
                        Button {
                            selectedStatus = status
                        } label: {
                            HStack {
                                Text(status.rawValue)
                                if selectedStatus == status {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }

                if selectedMethod != .all || selectedStatus != .all {
                    Button("Reset Filters") {
                        selectedMethod = .all
                        selectedStatus = .all
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: hasGranularFilter ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
                        .font(.footnote.weight(.semibold))
                    Text("Filter")
                        .font(.footnote.weight(.semibold))
                }
                .foregroundColor(hasGranularFilter ? .accentColor : .primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Capsule().fill(Color.secondary.opacity(0.12)))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }

    private func filterChip(
        title: String,
        count: Int = 0,
        countColor: Color = .secondary,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.footnote.weight(.semibold))
                if count > 0 {
                    Text("\(count)")
                        .font(.caption2.weight(.bold))
                        .monospacedDigit()
                        .foregroundColor(isSelected ? .white : countColor)
                }
            }
            .foregroundColor(isSelected ? .white : .primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                Capsule().fill(isSelected ? Color.accentColor : Color.secondary.opacity(0.12))
            )
            .animation(.easeInOut(duration: 0.15), value: isSelected)
        }
        .buttonStyle(.plain)
    }

    private var requestsSummaryHeader: some View {
        let items = filteredTransactions
        let errorCount = items.reduce(0) { partial, transaction in
            let isFailure = transaction.state == .failed || transaction.state == .blocked
            let isErrorStatus = (transaction.response?.statusCode ?? 0) >= 400
            return isFailure || isErrorStatus ? partial + 1 : partial
        }
        let durations = items.compactMap { $0.metrics.duration }
        var parts = [items.count == 1 ? "1 request" : "\(items.count) requests"]
        if errorCount > 0 {
            parts.append(errorCount == 1 ? "1 error" : "\(errorCount) errors")
        }
        if !durations.isEmpty {
            parts.append("avg \(TimingMetrics.format(durations.reduce(0, +) / Double(durations.count)))")
        }
        return Text(parts.joined(separator: " · "))
            .font(.footnote)
            .foregroundColor(.secondary)
            .textCase(nil)
    }

    private func endpointGroupRow(_ group: EndpointGroup) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(group.normalizedPath.wrappablePath)
                    .font(.footnote.weight(.medium))
                    .foregroundColor(.primary)
                    .lineLimit(NetScopeTheme.pathLineLimit)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer()

                Text("\(group.count)")
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(.primary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.14))
                    .cornerRadius(6)
                    .monospacedDigit()
            }

            HStack(spacing: 6) {
                if !group.host.isEmpty {
                    Text(group.host)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }

                if group.failureCount > 0 {
                    Text("\(group.failureCount) failed")
                        .font(.caption2.weight(.medium))
                        .foregroundColor(.red)
                }

                Spacer()

                if let average = group.averageDuration {
                    Text("avg \(TimingMetrics.format(average))")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                }
            }
        }
        .padding(.vertical, 2)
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
        NetScopeClipboard.copy(text)
        toastMessage = label
    }
}

// MARK: - Group Detail List

private struct EndpointGroupTransactionsView: View {
    let group: EndpointGroup
    let store: NetworkTransactionStore
    let ruleStore: RuleStore
    let preferredScheme: ColorScheme

    var body: some View {
        List {
            Section("History (\(group.transactions.count))") {
                ForEach(group.transactions) { transaction in
                    NavigationLink {
                        TransactionDetailView(
                            transaction: transaction,
                            store: store,
                            ruleStore: ruleStore,
                            preferredScheme: preferredScheme
                        )
                    } label: {
                        TransactionRowView(transaction: transaction)
                    }
                    .listRowInsets(EdgeInsets(top: 4, leading: 14, bottom: 4, trailing: 14))
                }
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .navigationTitle(group.normalizedPath)
    }
}
