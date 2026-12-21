import Foundation
import SwiftUI

// MARK: - NetScope

public final class NetScope: @unchecked Sendable {
    public static let shared = NetScope()

    public let store: NetworkTransactionStore
    public let pipeline: NetworkPipeline
    public let ruleStore: RuleStore

    private let lock = NSLock()
    private var running = false
    private var currentConfiguration = NetScopeConfiguration.default

    private init() {
        self.store = NetworkTransactionStore(capacity: NetScopeConfiguration.default.maxStoredTransactions)
        self.pipeline = NetworkPipeline()
        self.ruleStore = RuleStore()
    }

    public var isRunning: Bool {
        lock.lock()
        let value = running
        lock.unlock()
        return value
    }

    public var configuration: NetScopeConfiguration {
        lock.lock()
        let value = currentConfiguration
        lock.unlock()
        return value
    }

    public func start(configuration: NetScopeConfiguration = .default) {
        lock.lock()
        currentConfiguration = configuration
        running = true
        lock.unlock()

        store.updateCapacity(configuration.maxStoredTransactions)
        if configuration.enableAutomaticInterception {
            URLProtocol.registerClass(NetScopeURLProtocol.self)
            SessionConfigurationSwizzler.shared.setEnabled(true)
        } else {
            URLProtocol.unregisterClass(NetScopeURLProtocol.self)
            SessionConfigurationSwizzler.shared.setEnabled(false)
        }

        #if canImport(UIKit)
        DispatchQueue.main.async {
            if configuration.enableFloatingButton {
                InspectorLauncher.shared.showFloatingButton(store: self.store, ruleStore: self.ruleStore)
            } else {
                InspectorLauncher.shared.hideFloatingButton()
            }

            if configuration.enableShakeGesture {
                InspectorLauncher.shared.enableShakeGesture(store: self.store, ruleStore: self.ruleStore)
            } else {
                InspectorLauncher.shared.disableShakeGesture()
            }
        }
        #endif
    }

    public func stop() {
        lock.lock()
        running = false
        lock.unlock()

        URLProtocol.unregisterClass(NetScopeURLProtocol.self)
        SessionConfigurationSwizzler.shared.setEnabled(false)

        #if canImport(UIKit)
        DispatchQueue.main.async {
            InspectorLauncher.shared.hideFloatingButton()
            InspectorLauncher.shared.disableShakeGesture()
        }
        #endif
    }

    public func inject(into configuration: URLSessionConfiguration) {
        SessionConfigurationSwizzler.inject(into: configuration)
    }

    public func clear() {
        store.clear()
    }

    public func replay(_ transaction: NetworkTransaction) {
        let sourceRequest = store.wireRequest(for: transaction.id) ?? transaction.request
        var request = URLRequest(url: sourceRequest.url)
        request.httpMethod = sourceRequest.method
        request.allHTTPHeaderFields = sourceRequest.headers
        request.httpBody = sourceRequest.body

        let sessionConfiguration = URLSessionConfiguration.default
        if !configuration.enableAutomaticInterception {
            inject(into: sessionConfiguration)
        }
        let session = URLSession(configuration: sessionConfiguration)
        let task = session.dataTask(with: request) { _, _, _ in
            session.finishTasksAndInvalidate()
        }
        task.resume()
    }

    @MainActor
    public func makeInspectorView() -> InspectorView {
        InspectorView(store: store, ruleStore: ruleStore)
    }

    #if canImport(UIKit)
    @MainActor
    public func presentInspector() {
        InspectorLauncher.shared.presentInspector(store: store, ruleStore: ruleStore)
    }

    @MainActor
    public func dismissInspector() {
        InspectorLauncher.shared.dismissInspector()
    }

    @MainActor
    public func showFloatingButton(in windowScene: UIWindowScene? = nil) {
        InspectorLauncher.shared.showFloatingButton(in: windowScene, store: store, ruleStore: ruleStore)
    }

    @MainActor
    public func hideFloatingButton() {
        InspectorLauncher.shared.hideFloatingButton()
    }
    #endif
}
