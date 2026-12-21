import Foundation
import Combine

// MARK: - Rule Store

public final class RuleStore: ObservableObject, @unchecked Sendable {
    @MainActor @Published public private(set) var rules: [NetworkRule] = []
    @MainActor @Published public private(set) var throttleProfile: NetworkThrottleProfile = .disabled

    private let lock = NSLock()
    private var storedRules: [NetworkRule] = []
    private var storedThrottle: NetworkThrottleProfile = .disabled
    private var revision: UInt64 = 0
    @MainActor private var publishedRevision: UInt64 = 0

    private let userDefaults: UserDefaults?
    private let rulesKey: String
    private let throttleKey: String

    public init(
        userDefaults: UserDefaults? = .standard,
        storageKeyPrefix: String = "com.netscope"
    ) {
        self.userDefaults = userDefaults
        self.rulesKey = "\(storageKeyPrefix).rules"
        self.throttleKey = "\(storageKeyPrefix).throttle"

        if let userDefaults {
            if let data = userDefaults.data(forKey: rulesKey),
               let decoded = try? JSONDecoder().decode([NetworkRule].self, from: data) {
                storedRules = decoded
            }
            if let rawProfile = userDefaults.string(forKey: throttleKey),
               let profile = NetworkThrottleProfile(rawValue: rawProfile) {
                storedThrottle = profile
            }
        }

        let initialRules = storedRules
        let initialThrottle = storedThrottle
        publish(rules: initialRules, throttle: initialThrottle, revision: 0)
    }

    public func add(_ rule: NetworkRule) {
        let snapshot: ([NetworkRule], NetworkThrottleProfile, UInt64)
        lock.lock()
        storedRules.insert(rule, at: 0)
        persistRulesLocked()
        revision &+= 1
        snapshot = (storedRules, storedThrottle, revision)
        lock.unlock()

        publish(rules: snapshot.0, throttle: snapshot.1, revision: snapshot.2)
    }

    public func update(_ rule: NetworkRule) {
        let snapshot: ([NetworkRule], NetworkThrottleProfile, UInt64)?
        lock.lock()
        if let index = storedRules.firstIndex(where: { $0.id == rule.id }) {
            storedRules[index] = rule
            persistRulesLocked()
            revision &+= 1
            snapshot = (storedRules, storedThrottle, revision)
        } else {
            snapshot = nil
        }
        lock.unlock()

        if let snapshot {
            publish(rules: snapshot.0, throttle: snapshot.1, revision: snapshot.2)
        }
    }

    public func toggle(id: UUID) {
        let snapshot: ([NetworkRule], NetworkThrottleProfile, UInt64)?
        lock.lock()
        if let index = storedRules.firstIndex(where: { $0.id == id }) {
            storedRules[index].isEnabled.toggle()
            persistRulesLocked()
            revision &+= 1
            snapshot = (storedRules, storedThrottle, revision)
        } else {
            snapshot = nil
        }
        lock.unlock()

        if let snapshot {
            publish(rules: snapshot.0, throttle: snapshot.1, revision: snapshot.2)
        }
    }

    public func delete(id: UUID) {
        let snapshot: ([NetworkRule], NetworkThrottleProfile, UInt64)
        lock.lock()
        storedRules.removeAll { $0.id == id }
        persistRulesLocked()
        revision &+= 1
        snapshot = (storedRules, storedThrottle, revision)
        lock.unlock()

        publish(rules: snapshot.0, throttle: snapshot.1, revision: snapshot.2)
    }

    public func deleteAll() {
        let snapshot: ([NetworkRule], NetworkThrottleProfile, UInt64)
        lock.lock()
        storedRules.removeAll()
        persistRulesLocked()
        revision &+= 1
        snapshot = (storedRules, storedThrottle, revision)
        lock.unlock()

        publish(rules: snapshot.0, throttle: snapshot.1, revision: snapshot.2)
    }

    public func setThrottleProfile(_ profile: NetworkThrottleProfile) {
        let snapshot: ([NetworkRule], NetworkThrottleProfile, UInt64)
        lock.lock()
        storedThrottle = profile
        userDefaults?.set(profile.rawValue, forKey: throttleKey)
        revision &+= 1
        snapshot = (storedRules, storedThrottle, revision)
        lock.unlock()

        publish(rules: snapshot.0, throttle: snapshot.1, revision: snapshot.2)
    }

    public func allRules() -> [NetworkRule] {
        lock.lock()
        let copy = storedRules
        lock.unlock()
        return copy
    }

    public func currentThrottleProfile() -> NetworkThrottleProfile {
        lock.lock()
        let value = storedThrottle
        lock.unlock()
        return value
    }

    public var activeRulesCount: Int {
        lock.lock()
        let count = storedRules.reduce(0) { $0 + ($1.isEnabled ? 1 : 0) }
        lock.unlock()
        return count
    }

    public var hasActiveRulesOrThrottle: Bool {
        lock.lock()
        let hasActive = storedThrottle.isActive || storedRules.contains { $0.isEnabled }
        lock.unlock()
        return hasActive
    }

    private func persistRulesLocked() {
        guard let userDefaults else {
            return
        }
        if let data = try? JSONEncoder().encode(storedRules) {
            userDefaults.set(data, forKey: rulesKey)
        }
    }

    private func publish(rules: [NetworkRule], throttle: NetworkThrottleProfile, revision: UInt64) {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                guard revision >= self.publishedRevision else {
                    return
                }
                self.publishedRevision = revision
                self.rules = rules
                self.throttleProfile = throttle
            }
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self else {
                    return
                }
                MainActor.assumeIsolated {
                    guard revision >= self.publishedRevision else {
                        return
                    }
                    self.publishedRevision = revision
                    self.rules = rules
                    self.throttleProfile = throttle
                }
            }
        }
    }
}
