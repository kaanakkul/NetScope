import SwiftUI

// MARK: - View Modifier

public extension View {
    func netScopeInspector(
        isPresented: Binding<Bool>,
        store: NetworkTransactionStore = NetScope.shared.store,
        ruleStore: RuleStore = NetScope.shared.ruleStore
    ) -> some View {
        sheet(isPresented: isPresented) {
            InspectorView(store: store, ruleStore: ruleStore) {
                isPresented.wrappedValue = false
            }
        }
    }
}
