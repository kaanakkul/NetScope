import Foundation
import ObjectiveC

// MARK: - Swizzler

final class SessionConfigurationSwizzler: @unchecked Sendable {
    static let shared = SessionConfigurationSwizzler()

    private let lock = NSLock()
    private var hasSwizzled = false
    private var enabled = false

    private init() {}

    func setEnabled(_ isEnabled: Bool) {
        lock.lock()
        enabled = isEnabled
        if isEnabled && !hasSwizzled {
            swizzleConfigurationClassMethods()
            hasSwizzled = true
        }
        lock.unlock()
    }

    var isEnabled: Bool {
        lock.lock()
        let value = enabled
        lock.unlock()
        return value
    }

    static func inject(into configuration: URLSessionConfiguration) {
        var classes = configuration.protocolClasses ?? []
        if !classes.contains(where: { $0 == NetScopeURLProtocol.self }) {
            classes.insert(NetScopeURLProtocol.self, at: 0)
            configuration.protocolClasses = classes
        }
    }

    static func strip(from configuration: URLSessionConfiguration) {
        guard let classes = configuration.protocolClasses else {
            return
        }
        let filtered = classes.filter { $0 != NetScopeURLProtocol.self }
        if filtered.count != classes.count {
            configuration.protocolClasses = filtered
        }
    }

    private func swizzleConfigurationClassMethods() {
        let defaultOriginal = #selector(getter: URLSessionConfiguration.default)
        let defaultSwizzled = #selector(URLSessionConfiguration.netScope_defaultConfiguration)
        exchangeClassMethod(original: defaultOriginal, swizzled: defaultSwizzled)

        let ephemeralOriginal = #selector(getter: URLSessionConfiguration.ephemeral)
        let ephemeralSwizzled = #selector(URLSessionConfiguration.netScope_ephemeralConfiguration)
        exchangeClassMethod(original: ephemeralOriginal, swizzled: ephemeralSwizzled)
    }

    private func exchangeClassMethod(original: Selector, swizzled: Selector) {
        guard
            let originalMethod = class_getClassMethod(URLSessionConfiguration.self, original),
            let swizzledMethod = class_getClassMethod(URLSessionConfiguration.self, swizzled)
        else {
            return
        }
        method_exchangeImplementations(originalMethod, swizzledMethod)
    }
}

private extension URLSessionConfiguration {
    @objc dynamic class func netScope_defaultConfiguration() -> URLSessionConfiguration {
        let configuration = netScope_defaultConfiguration()
        if SessionConfigurationSwizzler.shared.isEnabled {
            SessionConfigurationSwizzler.inject(into: configuration)
        }
        return configuration
    }

    @objc dynamic class func netScope_ephemeralConfiguration() -> URLSessionConfiguration {
        let configuration = netScope_ephemeralConfiguration()
        if SessionConfigurationSwizzler.shared.isEnabled {
            SessionConfigurationSwizzler.inject(into: configuration)
        }
        return configuration
    }
}
