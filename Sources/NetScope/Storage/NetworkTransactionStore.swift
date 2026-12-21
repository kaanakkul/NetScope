import Foundation
import Combine

// MARK: - Filters

public enum StatusFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "All"
    case errors = "Errors"
    case mocked = "Mocked"
    case success = "2xx"
    case redirect = "3xx"
    case clientError = "4xx"
    case serverError = "5xx"
    case failed = "Failed"

    public var id: String { rawValue }
}

public enum MethodFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "All"
    case get = "GET"
    case post = "POST"
    case put = "PUT"
    case patch = "PATCH"
    case delete = "DELETE"

    public var id: String { rawValue }
}

// MARK: - Activity Event

public struct ActivityEvent: Equatable, Sendable {
    public enum Kind: Sendable, Equatable {
        case started
        case succeeded
        case failed
        case blocked
        case mocked
    }

    public let id: UUID
    public let kind: Kind

    public init(id: UUID = UUID(), kind: Kind) {
        self.id = id
        self.kind = kind
    }
}

// MARK: - Store

public final class NetworkTransactionStore: ObservableObject, @unchecked Sendable {
    @MainActor @Published public private(set) var transactions: [NetworkTransaction] = []
    @MainActor @Published public private(set) var activeRequestCount: Int = 0
    @MainActor @Published public private(set) var totalRequestCount: Int = 0
    @MainActor @Published public private(set) var errorRequestCount: Int = 0
    @MainActor @Published public private(set) var lastEvent: ActivityEvent?

    private let lock = NSLock()
    private var buffer: [NetworkTransaction] = []
    private var wireRequests: [UUID: RequestSnapshot] = [:]
    private var capacity: Int
    private var revision: UInt64 = 0
    @MainActor private var publishedRevision: UInt64 = 0

    public init(capacity: Int = 500) {
        self.capacity = max(1, capacity)
    }

    public func updateCapacity(_ newCapacity: Int) {
        let snapshot: (items: [NetworkTransaction], revision: UInt64)?
        lock.lock()
        capacity = max(1, newCapacity)
        if buffer.count > capacity {
            let overflow = buffer.suffix(buffer.count - capacity)
            for evicted in overflow {
                wireRequests.removeValue(forKey: evicted.id)
            }
            buffer.removeLast(buffer.count - capacity)
            revision &+= 1
            snapshot = (buffer, revision)
        } else {
            snapshot = nil
        }
        lock.unlock()

        if let snapshot {
            publish(snapshot.items, revision: snapshot.revision, event: nil)
        }
    }

    public func recordStart(_ transaction: NetworkTransaction, wireRequest: RequestSnapshot? = nil) {
        let snapshot: (items: [NetworkTransaction], revision: UInt64)
        lock.lock()
        buffer.insert(transaction, at: 0)
        if let wireRequest {
            wireRequests[transaction.id] = wireRequest
        }
        if buffer.count > capacity {
            let overflow = buffer.suffix(buffer.count - capacity)
            for evicted in overflow {
                wireRequests.removeValue(forKey: evicted.id)
            }
            buffer.removeLast(buffer.count - capacity)
        }
        revision &+= 1
        snapshot = (buffer, revision)
        lock.unlock()

        publish(snapshot.items, revision: snapshot.revision, event: ActivityEvent(kind: .started))
    }

    public func recordCompletion(
        id: UUID,
        response: ResponseSnapshot,
        metrics: TimingMetrics,
        isMocked: Bool = false,
        isModified: Bool = false,
        appliedRuleName: String? = nil
    ) {
        let snapshot: (items: [NetworkTransaction], revision: UInt64)?
        lock.lock()
        if let index = buffer.firstIndex(where: { $0.id == id }) {
            buffer[index].response = response
            buffer[index].metrics = metrics
            buffer[index].state = .completed
            buffer[index].isMocked = isMocked
            buffer[index].isModified = isModified
            buffer[index].appliedRuleName = appliedRuleName
            revision &+= 1
            snapshot = (buffer, revision)
        } else {
            snapshot = nil
        }
        lock.unlock()

        if let snapshot {
            let kind: ActivityEvent.Kind
            if isMocked {
                kind = .mocked
            } else if response.statusCode >= 400 {
                kind = .failed
            } else {
                kind = .succeeded
            }
            publish(snapshot.items, revision: snapshot.revision, event: ActivityEvent(kind: kind))
        }
    }

    public func recordFailure(
        id: UUID,
        error: NetworkErrorSnapshot,
        metrics: TimingMetrics,
        state: TransactionState = .failed,
        appliedRuleName: String? = nil
    ) {
        let snapshot: (items: [NetworkTransaction], revision: UInt64)?
        lock.lock()
        if let index = buffer.firstIndex(where: { $0.id == id }) {
            buffer[index].error = error
            buffer[index].metrics = metrics
            buffer[index].state = state
            buffer[index].appliedRuleName = appliedRuleName
            revision &+= 1
            snapshot = (buffer, revision)
        } else {
            snapshot = nil
        }
        lock.unlock()

        if let snapshot {
            let kind: ActivityEvent.Kind = state == .blocked ? .blocked : .failed
            publish(snapshot.items, revision: snapshot.revision, event: ActivityEvent(kind: kind))
        }
    }

    public func clear() {
        let snapshot: (items: [NetworkTransaction], revision: UInt64)
        lock.lock()
        buffer.removeAll()
        wireRequests.removeAll()
        revision &+= 1
        snapshot = ([], revision)
        lock.unlock()

        publish(snapshot.items, revision: snapshot.revision, event: nil)
    }

    func wireRequest(for id: UUID) -> RequestSnapshot? {
        lock.lock()
        let request = wireRequests[id]
        lock.unlock()
        return request
    }

    public func allTransactions() -> [NetworkTransaction] {
        lock.lock()
        let copy = buffer
        lock.unlock()
        return copy
    }

    public func transaction(id: UUID) -> NetworkTransaction? {
        lock.lock()
        let found = buffer.first { $0.id == id }
        lock.unlock()
        return found
    }

    public func filteredTransactions(
        searchText: String = "",
        method: MethodFilter = .all,
        status: StatusFilter = .all
    ) -> [NetworkTransaction] {
        let items = allTransactions()
        return Self.filter(items, searchText: searchText, method: method, status: status)
    }

    public static func filter(
        _ items: [NetworkTransaction],
        searchText: String,
        method: MethodFilter,
        status: StatusFilter
    ) -> [NetworkTransaction] {
        let trimmedQuery = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        return items.filter { transaction in
            if method != .all && transaction.request.method != method.rawValue {
                return false
            }

            switch status {
            case .all:
                break
            case .errors:
                let isFailure = transaction.state == .failed || transaction.state == .blocked
                let isErrorStatus = (transaction.response?.statusCode ?? 0) >= 400
                guard isFailure || isErrorStatus else { return false }
            case .success:
                guard transaction.response?.statusCategory == .success else { return false }
            case .redirect:
                guard transaction.response?.statusCategory == .redirection else { return false }
            case .clientError:
                guard transaction.response?.statusCategory == .clientError else { return false }
            case .serverError:
                guard transaction.response?.statusCategory == .serverError else { return false }
            case .failed:
                guard transaction.state == .failed || transaction.state == .blocked else { return false }
            case .mocked:
                guard transaction.isMocked else { return false }
            }

            if !trimmedQuery.isEmpty {
                let urlMatch = transaction.request.url.absoluteString.lowercased().contains(trimmedQuery)
                let methodMatch = transaction.request.method.lowercased().contains(trimmedQuery)
                let statusMatch = transaction.response.map { String($0.statusCode).contains(trimmedQuery) } ?? false
                let errorMatch = transaction.error?.localizedDescription.lowercased().contains(trimmedQuery) ?? false
                if !urlMatch && !methodMatch && !statusMatch && !errorMatch {
                    return false
                }
            }

            return true
        }
    }

    private func publish(_ items: [NetworkTransaction], revision: UInt64, event: ActivityEvent?) {
        let activeCount = items.reduce(0) { $0 + ($1.state == .pending ? 1 : 0) }
        let totalCount = items.count
        let errorCount = items.reduce(0) { partial, tx in
            if tx.state == .failed || tx.state == .blocked {
                return partial + 1
            }
            if let code = tx.response?.statusCode, code >= 400 {
                return partial + 1
            }
            return partial
        }

        if Thread.isMainThread {
            MainActor.assumeIsolated {
                guard revision >= self.publishedRevision else {
                    return
                }
                self.publishedRevision = revision
                self.transactions = items
                self.activeRequestCount = activeCount
                self.totalRequestCount = totalCount
                self.errorRequestCount = errorCount
                if let event {
                    self.lastEvent = event
                }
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
                    self.transactions = items
                    self.activeRequestCount = activeCount
                    self.totalRequestCount = totalCount
                    self.errorRequestCount = errorCount
                    if let event {
                        self.lastEvent = event
                    }
                }
            }
        }
    }
}
