import Foundation

// MARK: - Challenge Sender Bridge

private final class ChallengeSenderBridge: NSObject, URLAuthenticationChallengeSender, @unchecked Sendable {
    private let lock = NSLock()
    private var completionHandler: ((URLSession.AuthChallengeDisposition, URLCredential?) -> Void)?

    init(completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        self.completionHandler = completionHandler
        super.init()
    }

    private func resolve(disposition: URLSession.AuthChallengeDisposition, credential: URLCredential?) {
        lock.lock()
        let handler = completionHandler
        completionHandler = nil
        lock.unlock()
        handler?(disposition, credential)
    }

    func use(_ credential: URLCredential, for challenge: URLAuthenticationChallenge) {
        resolve(disposition: .useCredential, credential: credential)
    }

    func continueWithoutCredential(for challenge: URLAuthenticationChallenge) {
        resolve(disposition: .useCredential, credential: nil)
    }

    func cancel(_ challenge: URLAuthenticationChallenge) {
        resolve(disposition: .cancelAuthenticationChallenge, credential: nil)
    }

    func performDefaultHandling(for challenge: URLAuthenticationChallenge) {
        resolve(disposition: .performDefaultHandling, credential: nil)
    }

    func rejectProtectionSpaceAndContinue(with challenge: URLAuthenticationChallenge) {
        resolve(disposition: .rejectProtectionSpace, credential: nil)
    }
}

// MARK: - Forwarding Session Coordinator

final class ForwardingSessionCoordinator: NSObject, URLSessionDataDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = ForwardingSessionCoordinator()

    private let lock = NSLock()
    private var activeProtocols: [Int: NetScopeURLProtocol] = [:]
    private var forwardingProtocolClasses: [AnyClass]?
    private lazy var session: URLSession = buildSession()

    private override init() {
        super.init()
    }

    func configureForwardingProtocolClasses(_ classes: [AnyClass]?) {
        lock.lock()
        let oldSession = session
        forwardingProtocolClasses = classes
        session = buildSession()
        lock.unlock()
        oldSession.invalidateAndCancel()
    }

    func startTask(for request: URLRequest, protocolHandler: NetScopeURLProtocol) -> URLSessionDataTask {
        lock.lock()
        let currentSession = session
        let task = currentSession.dataTask(with: request)
        activeProtocols[task.taskIdentifier] = protocolHandler
        lock.unlock()
        task.resume()
        return task
    }

    func unregister(taskIdentifier: Int) {
        lock.lock()
        activeProtocols.removeValue(forKey: taskIdentifier)
        lock.unlock()
    }

    private func handler(for taskIdentifier: Int) -> NetScopeURLProtocol? {
        lock.lock()
        let handler = activeProtocols[taskIdentifier]
        lock.unlock()
        return handler
    }

    private func buildSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        SessionConfigurationSwizzler.strip(from: configuration)
        if let forwardingProtocolClasses {
            configuration.protocolClasses = forwardingProtocolClasses.filter { $0 != NetScopeURLProtocol.self }
        } else {
            let defaults = configuration.protocolClasses ?? []
            configuration.protocolClasses = defaults.filter { $0 != NetScopeURLProtocol.self }
        }
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let protocolHandler = handler(for: dataTask.taskIdentifier) else {
            completionHandler(.cancel)
            return
        }
        protocolHandler.handleReceivedResponse(response)
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        handler(for: dataTask.taskIdentifier)?.handleReceivedData(data)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didFinishCollecting metrics: URLSessionTaskMetrics
    ) {
        handler(for: task.taskIdentifier)?.handleCollectedMetrics(metrics)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let protocolHandler = handler(for: task.taskIdentifier)
        unregister(taskIdentifier: task.taskIdentifier)
        protocolHandler?.handleCompleted(error: error)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let protocolHandler = handler(for: task.taskIdentifier) else {
            completionHandler(nil)
            return
        }
        protocolHandler.handleRedirect(response: response, newRequest: request)
        completionHandler(nil)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard let protocolHandler = handler(for: task.taskIdentifier) else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        protocolHandler.handleAuthenticationChallenge(challenge, completionHandler: completionHandler)
    }
}

// MARK: - URLProtocol

public final class NetScopeURLProtocol: URLProtocol, @unchecked Sendable {
    private static let handledKey = "com.netscope.urlprotocol.handled"
    private static let streamBufferSize = 16_384

    private let stateLock = NSLock()
    private var activeTask: URLSessionDataTask?
    private var pendingWorkItem: DispatchWorkItem?
    private var isStopped = false

    private var transactionID = UUID()
    private var startDate = Date()
    private var requestSnapshot: RequestSnapshot?
    private var receivedResponse: URLResponse?
    private var receivedData = Data()
    private var capturedBodySize = 0
    private var shouldBufferForPipeline = false
    private var collectedMetrics: URLSessionTaskMetrics?
    private var captureConfiguration = NetScopeConfiguration.default
    private var appliedRuleName: String?
    private var wasRequestModified = false

    public override class func canInit(with request: URLRequest) -> Bool {
        shouldIntercept(request: request)
    }

    public override class func canInit(with task: URLSessionTask) -> Bool {
        guard let request = task.currentRequest ?? task.originalRequest else {
            return false
        }
        return shouldIntercept(request: request)
    }

    public override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    private class func shouldIntercept(request: URLRequest) -> Bool {
        guard NetScope.shared.isRunning else {
            return false
        }
        if URLProtocol.property(forKey: handledKey, in: request) != nil {
            return false
        }
        guard let url = request.url else {
            return false
        }
        return NetScope.shared.configuration.shouldCapture(url: url)
    }

    public override func startLoading() {
        let config = NetScope.shared.configuration
        let now = Date()
        let txID = UUID()

        let fullBody = Self.extractBody(from: request)
        let storedBody = Self.truncatedBody(from: fullBody, configuration: config)
        let rawHeaders = request.allHTTPHeaderFields ?? [:]
        let redactedRequestHeaders = config.redactedHeaders(rawHeaders)

        guard let url = request.url else {
            let error = NSError(
                domain: NSURLErrorDomain,
                code: NSURLErrorBadURL,
                userInfo: [NSLocalizedDescriptionKey: "Missing request URL"]
            )
            client?.urlProtocol(self, didFailWithError: error)
            return
        }

        let wireSnapshot = RequestSnapshot(
            url: url,
            method: request.httpMethod ?? "GET",
            headers: rawHeaders,
            body: fullBody,
            bodySize: fullBody?.count ?? 0,
            timestamp: now
        )

        let storedSnapshot = RequestSnapshot(
            url: url,
            method: wireSnapshot.method,
            headers: redactedRequestHeaders,
            body: storedBody,
            bodySize: fullBody?.count ?? 0,
            timestamp: now
        )

        let rules = NetScope.shared.ruleStore.allRules()
        let throttle = NetScope.shared.ruleStore.currentThrottleProfile()
        let shouldBuffer = NetScope.shared.pipeline.hasInterceptors
            || NetScope.shared.ruleStore.hasActiveRulesOrThrottle

        stateLock.lock()
        transactionID = txID
        startDate = now
        requestSnapshot = wireSnapshot
        captureConfiguration = config
        receivedData = Data()
        capturedBodySize = 0
        receivedResponse = nil
        collectedMetrics = nil
        shouldBufferForPipeline = shouldBuffer
        appliedRuleName = nil
        wasRequestModified = false
        isStopped = false
        stateLock.unlock()

        let transaction = NetworkTransaction(
            id: txID,
            request: storedSnapshot,
            metrics: TimingMetrics(startDate: now),
            state: .pending
        )
        NetScope.shared.store.recordStart(transaction, wireRequest: wireSnapshot)

        let ruleEvaluation = RuleEngine.evaluateRequest(wireSnapshot, rules: rules, throttle: throttle)
        var finalAction = ruleEvaluation.action
        let resolvedRuleName = ruleEvaluation.appliedRuleName
        var requestModified = ruleEvaluation.isModified

        if case .proceed(let ruleMutation) = ruleEvaluation.action {
            let mutatedRequestSnapshot: RequestSnapshot
            if let ruleMutation {
                mutatedRequestSnapshot = RequestSnapshot(
                    url: ruleMutation.url ?? wireSnapshot.url,
                    method: ruleMutation.method ?? wireSnapshot.method,
                    headers: ruleMutation.headers ?? wireSnapshot.headers,
                    body: ruleMutation.body ?? wireSnapshot.body,
                    timestamp: wireSnapshot.timestamp
                )
            } else {
                mutatedRequestSnapshot = wireSnapshot
            }

            let pipelineAction = NetScope.shared.pipeline.evaluateRequest(mutatedRequestSnapshot)
            switch pipelineAction {
            case .proceed(let pipelineMutation):
                if let merged = Self.mergeMutations(base: ruleMutation, overlay: pipelineMutation) {
                    finalAction = .proceed(merged)
                    if pipelineMutation != nil {
                        requestModified = requestModified || (pipelineMutation?.headers != nil || pipelineMutation?.body != nil || pipelineMutation?.method != nil || pipelineMutation?.url != nil)
                    }
                } else {
                    finalAction = .proceed(nil)
                }
            case .mock, .block, .timeout:
                finalAction = pipelineAction
            }
        }

        stateLock.lock()
        appliedRuleName = resolvedRuleName
        wasRequestModified = requestModified
        if case .proceed(let mutation) = finalAction, let mutation {
            requestSnapshot = RequestSnapshot(
                url: mutation.url ?? wireSnapshot.url,
                method: mutation.method ?? wireSnapshot.method,
                headers: mutation.headers ?? wireSnapshot.headers,
                body: mutation.body ?? wireSnapshot.body,
                timestamp: wireSnapshot.timestamp
            )
        }
        stateLock.unlock()

        switch finalAction {
        case .block(let code, let reason):
            let blockedError = NSError(
                domain: "NetScopeBlocked",
                code: code,
                userInfo: [NSLocalizedDescriptionKey: reason]
            )
            let endDate = Date()
            let metrics = TimingMetrics(startDate: now, endDate: endDate, duration: endDate.timeIntervalSince(now))
            NetScope.shared.store.recordFailure(
                id: txID,
                error: NetworkErrorSnapshot(error: blockedError),
                metrics: metrics,
                state: .blocked,
                appliedRuleName: resolvedRuleName
            )
            client?.urlProtocol(self, didFailWithError: blockedError)

        case .timeout(let afterSeconds):
            let workItem = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.stateLock.lock()
                let stopped = self.isStopped
                self.stateLock.unlock()
                guard !stopped else { return }

                let timeoutError = NSError(
                    domain: NSURLErrorDomain,
                    code: NSURLErrorTimedOut,
                    userInfo: [NSLocalizedDescriptionKey: "The request timed out (simulated by NetScope)."]
                )
                let endDate = Date()
                let metrics = TimingMetrics(startDate: now, endDate: endDate, duration: endDate.timeIntervalSince(now))
                NetScope.shared.store.recordFailure(
                    id: txID,
                    error: NetworkErrorSnapshot(error: timeoutError),
                    metrics: metrics,
                    state: .failed,
                    appliedRuleName: resolvedRuleName
                )
                self.client?.urlProtocol(self, didFailWithError: timeoutError)
            }
            stateLock.lock()
            pendingWorkItem = workItem
            let stopped = isStopped
            stateLock.unlock()
            if !stopped {
                DispatchQueue.global(qos: .userInitiated).asyncAfter(
                    deadline: .now() + max(0, afterSeconds),
                    execute: workItem
                )
            }

        case .mock(let mockResponse):
            deliverMockResponse(
                mockResponse,
                for: url,
                transactionID: txID,
                startDate: now,
                configuration: config,
                appliedRuleName: resolvedRuleName
            )

        case .proceed(let mutation):
            let forwardedRequest = Self.buildForwardedRequest(
                from: request,
                body: fullBody,
                mutation: mutation
            )
            let delay = mutation?.delay ?? 0
            if delay > 0 {
                let workItem = DispatchWorkItem { [weak self] in
                    self?.beginForwarding(forwardedRequest)
                }
                stateLock.lock()
                pendingWorkItem = workItem
                let stopped = isStopped
                stateLock.unlock()
                if !stopped {
                    DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + delay, execute: workItem)
                }
            } else {
                beginForwarding(forwardedRequest)
            }
        }
    }

    public override func stopLoading() {
        stateLock.lock()
        isStopped = true
        let workItem = pendingWorkItem
        pendingWorkItem = nil
        let task = activeTask
        activeTask = nil
        stateLock.unlock()

        workItem?.cancel()
        if let task {
            ForwardingSessionCoordinator.shared.unregister(taskIdentifier: task.taskIdentifier)
            task.cancel()
        }
    }

    fileprivate func handleReceivedResponse(_ response: URLResponse) {
        stateLock.lock()
        guard !isStopped else {
            stateLock.unlock()
            return
        }
        receivedResponse = response
        let bufferForPipeline = shouldBufferForPipeline
        stateLock.unlock()

        if !bufferForPipeline {
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        }
    }

    fileprivate func handleReceivedData(_ data: Data) {
        stateLock.lock()
        guard !isStopped else {
            stateLock.unlock()
            return
        }
        capturedBodySize += data.count
        let bufferForPipeline = shouldBufferForPipeline
        let maxBytes = captureConfiguration.maxBodyCaptureBytes
        let captureBody = captureConfiguration.captureBodyEnabled

        if bufferForPipeline {
            receivedData.append(data)
        } else if captureBody && receivedData.count < maxBytes {
            let remaining = maxBytes - receivedData.count
            if data.count <= remaining {
                receivedData.append(data)
            } else {
                receivedData.append(data.prefix(remaining))
            }
        }
        stateLock.unlock()

        if !bufferForPipeline {
            client?.urlProtocol(self, didLoad: data)
        }
    }

    fileprivate func handleCollectedMetrics(_ metrics: URLSessionTaskMetrics) {
        stateLock.lock()
        collectedMetrics = metrics
        stateLock.unlock()
    }

    fileprivate func handleRedirect(response: HTTPURLResponse, newRequest: URLRequest) {
        stateLock.lock()
        guard !isStopped else {
            stateLock.unlock()
            return
        }
        stateLock.unlock()

        let mutableNewRequest = (newRequest as NSURLRequest).mutableCopy() as? NSMutableURLRequest
        if let mutableNewRequest {
            URLProtocol.removeProperty(forKey: Self.handledKey, in: mutableNewRequest)
            client?.urlProtocol(self, wasRedirectedTo: mutableNewRequest as URLRequest, redirectResponse: response)
        } else {
            client?.urlProtocol(self, wasRedirectedTo: newRequest, redirectResponse: response)
        }
    }

    fileprivate func handleAuthenticationChallenge(
        _ challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        stateLock.lock()
        let stopped = isStopped
        stateLock.unlock()

        guard !stopped, let client else {
            completionHandler(.performDefaultHandling, nil)
            return
        }

        let bridge = ChallengeSenderBridge(completionHandler: completionHandler)
        let bridgedChallenge = URLAuthenticationChallenge(authenticationChallenge: challenge, sender: bridge)
        client.urlProtocol(self, didReceive: bridgedChallenge)
    }

    fileprivate func handleCompleted(error: Error?) {
        stateLock.lock()
        guard !isStopped else {
            stateLock.unlock()
            return
        }
        let txID = transactionID
        let start = startDate
        let reqSnapshot = requestSnapshot
        let response = receivedResponse
        let data = receivedData
        let totalSize = capturedBodySize
        let bufferForPipeline = shouldBufferForPipeline
        let taskMetrics = collectedMetrics
        let config = captureConfiguration
        let ruleName = appliedRuleName
        let reqModified = wasRequestModified
        activeTask = nil
        stateLock.unlock()

        let end = Date()
        let metrics = Self.buildTimingMetrics(startDate: start, endDate: end, taskMetrics: taskMetrics)

        if let error {
            NetScope.shared.store.recordFailure(
                id: txID,
                error: NetworkErrorSnapshot(error: error as NSError),
                metrics: metrics,
                state: .failed,
                appliedRuleName: ruleName
            )
            client?.urlProtocol(self, didFailWithError: error)
            return
        }

        let httpResponse = response as? HTTPURLResponse
        let statusCode = httpResponse?.statusCode ?? 0
        let rawResponseHeaders = Self.stringHeaders(from: httpResponse)
        let baseResponseSnapshot = ResponseSnapshot(
            statusCode: statusCode,
            headers: rawResponseHeaders,
            body: data.isEmpty ? nil : data,
            bodySize: totalSize,
            mimeType: response?.mimeType,
            timestamp: end
        )

        if bufferForPipeline, let reqSnapshot {
            let rules = NetScope.shared.ruleStore.allRules()
            let throttle = NetScope.shared.ruleStore.currentThrottleProfile()
            let ruleEvaluated = RuleEngine.evaluateResponse(
                baseResponseSnapshot,
                for: reqSnapshot,
                rules: rules,
                throttle: throttle
            )
            let pipelineEvaluated = NetScope.shared.pipeline.evaluateResponse(ruleEvaluated.response, for: reqSnapshot)
            let finalResponse = pipelineEvaluated.response
            let totalDelay = ruleEvaluated.delay + pipelineEvaluated.delay
            let finalRuleName = ruleEvaluated.appliedRuleName ?? ruleName
            let finalModified = reqModified || ruleEvaluated.isModified || (finalResponse != baseResponseSnapshot)

            let deliver = { [weak self] in
                guard let self else { return }
                self.stateLock.lock()
                let stopped = self.isStopped
                self.stateLock.unlock()
                guard !stopped else { return }

                let storedResponse = ResponseSnapshot(
                    statusCode: finalResponse.statusCode,
                    headers: config.redactedHeaders(finalResponse.headers),
                    body: Self.truncatedBody(from: finalResponse.body, configuration: config),
                    bodySize: finalResponse.bodySize,
                    mimeType: finalResponse.mimeType,
                    timestamp: Date()
                )
                let updatedMetrics = Self.buildTimingMetrics(
                    startDate: start,
                    endDate: storedResponse.timestamp,
                    taskMetrics: taskMetrics
                )
                NetScope.shared.store.recordCompletion(
                    id: txID,
                    response: storedResponse,
                    metrics: updatedMetrics,
                    isModified: finalModified,
                    appliedRuleName: finalRuleName
                )

                if let url = reqSnapshot.url as URL?,
                   let synthesized = HTTPURLResponse(
                       url: url,
                       statusCode: finalResponse.statusCode,
                       httpVersion: "HTTP/1.1",
                       headerFields: finalResponse.headers
                   ) {
                    self.client?.urlProtocol(self, didReceive: synthesized, cacheStoragePolicy: .notAllowed)
                } else if let response {
                    self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                }

                if let body = finalResponse.body, !body.isEmpty {
                    self.client?.urlProtocol(self, didLoad: body)
                }
                self.client?.urlProtocolDidFinishLoading(self)
            }

            if totalDelay > 0 {
                let workItem = DispatchWorkItem(block: deliver)
                stateLock.lock()
                pendingWorkItem = workItem
                let stopped = isStopped
                stateLock.unlock()
                if !stopped {
                    DispatchQueue.global(qos: .userInitiated).asyncAfter(
                        deadline: .now() + totalDelay,
                        execute: workItem
                    )
                }
            } else {
                deliver()
            }
            return
        }

        let storedResponse = ResponseSnapshot(
            statusCode: statusCode,
            headers: config.redactedHeaders(rawResponseHeaders),
            body: Self.truncatedBody(from: data.isEmpty ? nil : data, configuration: config),
            bodySize: totalSize,
            mimeType: response?.mimeType,
            timestamp: end
        )
        NetScope.shared.store.recordCompletion(
            id: txID,
            response: storedResponse,
            metrics: metrics,
            isModified: reqModified,
            appliedRuleName: ruleName
        )
        client?.urlProtocolDidFinishLoading(self)
    }

    private func beginForwarding(_ forwardedRequest: URLRequest) {
        stateLock.lock()
        guard !isStopped else {
            stateLock.unlock()
            return
        }
        pendingWorkItem = nil
        stateLock.unlock()

        let task = ForwardingSessionCoordinator.shared.startTask(for: forwardedRequest, protocolHandler: self)

        stateLock.lock()
        if isStopped {
            stateLock.unlock()
            ForwardingSessionCoordinator.shared.unregister(taskIdentifier: task.taskIdentifier)
            task.cancel()
            return
        }
        activeTask = task
        stateLock.unlock()
    }

    private func deliverMockResponse(
        _ mockResponse: MockResponse,
        for url: URL,
        transactionID: UUID,
        startDate: Date,
        configuration: NetScopeConfiguration,
        appliedRuleName: String?
    ) {
        let deliver = { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            let stopped = self.isStopped
            self.stateLock.unlock()
            guard !stopped else { return }

            let endDate = Date()
            let metrics = TimingMetrics(startDate: startDate, endDate: endDate, duration: endDate.timeIntervalSince(startDate))
            let mimeType = mockResponse.headers.first {
                $0.key.caseInsensitiveCompare("Content-Type") == .orderedSame
            }?.value

            let storedResponse = ResponseSnapshot(
                statusCode: mockResponse.statusCode,
                headers: configuration.redactedHeaders(mockResponse.headers),
                body: Self.truncatedBody(from: mockResponse.body, configuration: configuration),
                bodySize: mockResponse.body?.count ?? 0,
                mimeType: mimeType,
                timestamp: endDate
            )
            NetScope.shared.store.recordCompletion(
                id: transactionID,
                response: storedResponse,
                metrics: metrics,
                isMocked: true,
                appliedRuleName: appliedRuleName
            )

            if let httpResponse = HTTPURLResponse(
                url: url,
                statusCode: mockResponse.statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: mockResponse.headers
            ) {
                self.client?.urlProtocol(self, didReceive: httpResponse, cacheStoragePolicy: .notAllowed)
            }
            if let body = mockResponse.body, !body.isEmpty {
                self.client?.urlProtocol(self, didLoad: body)
            }
            self.client?.urlProtocolDidFinishLoading(self)
        }

        if mockResponse.delay > 0 {
            let workItem = DispatchWorkItem(block: deliver)
            stateLock.lock()
            pendingWorkItem = workItem
            let stopped = isStopped
            stateLock.unlock()
            if !stopped {
                DispatchQueue.global(qos: .userInitiated).asyncAfter(
                    deadline: .now() + mockResponse.delay,
                    execute: workItem
                )
            }
        } else {
            deliver()
        }
    }

    private static func mergeMutations(base: RequestMutation?, overlay: RequestMutation?) -> RequestMutation? {
        guard let base else { return overlay }
        guard let overlay else { return base }
        var merged = base
        if let url = overlay.url { merged.url = url }
        if let method = overlay.method { merged.method = method }
        if let headers = overlay.headers {
            var combined = merged.headers ?? [:]
            for (key, value) in headers {
                combined[key] = value
            }
            merged.headers = combined
        }
        if let body = overlay.body { merged.body = body }
        merged.delay += overlay.delay
        return merged
    }

    private static func buildForwardedRequest(
        from original: URLRequest,
        body: Data?,
        mutation: RequestMutation?
    ) -> URLRequest {
        let mutable = (original as NSURLRequest).mutableCopy() as? NSMutableURLRequest ?? NSMutableURLRequest(url: original.url!)

        mutable.httpBodyStream = nil
        if let mutation {
            if let url = mutation.url {
                mutable.url = url
            }
            if let method = mutation.method {
                mutable.httpMethod = method
            }
            if let headers = mutation.headers {
                mutable.allHTTPHeaderFields = headers
            }
            if let mutatedBody = mutation.body {
                mutable.httpBody = mutatedBody
            } else if let body {
                mutable.httpBody = body
            }
        } else if let body {
            mutable.httpBody = body
        }

        URLProtocol.setProperty(true, forKey: handledKey, in: mutable)
        return mutable as URLRequest
    }

    private static func extractBody(from request: URLRequest) -> Data? {
        if let httpBody = request.httpBody {
            return httpBody
        }
        guard let stream = request.httpBodyStream else {
            return nil
        }

        stream.open()
        defer { stream.close() }

        var result = Data()
        var buffer = [UInt8](repeating: 0, count: streamBufferSize)

        while stream.hasBytesAvailable {
            let bytesRead = stream.read(&buffer, maxLength: streamBufferSize)
            if bytesRead > 0 {
                result.append(buffer, count: bytesRead)
            } else {
                break
            }
        }

        return result.isEmpty ? nil : result
    }

    private static func truncatedBody(from data: Data?, configuration: NetScopeConfiguration) -> Data? {
        guard configuration.captureBodyEnabled, let data, !data.isEmpty else {
            return nil
        }
        if data.count > configuration.maxBodyCaptureBytes {
            return Data(data.prefix(configuration.maxBodyCaptureBytes))
        }
        return data
    }

    private static func stringHeaders(from response: HTTPURLResponse?) -> [String: String] {
        guard let allHeaderFields = response?.allHeaderFields else {
            return [:]
        }
        var result: [String: String] = [:]
        result.reserveCapacity(allHeaderFields.count)
        for (key, value) in allHeaderFields {
            result[String(describing: key)] = String(describing: value)
        }
        return result
    }

    private static func buildTimingMetrics(
        startDate: Date,
        endDate: Date,
        taskMetrics: URLSessionTaskMetrics?
    ) -> TimingMetrics {
        guard let transactionMetric = taskMetrics?.transactionMetrics.last else {
            return TimingMetrics(
                startDate: startDate,
                endDate: endDate,
                duration: max(0, endDate.timeIntervalSince(startDate))
            )
        }

        let dns = intervalBetween(transactionMetric.domainLookupStartDate, transactionMetric.domainLookupEndDate)
        let tls = intervalBetween(transactionMetric.secureConnectionStartDate, transactionMetric.secureConnectionEndDate)
        let ttfb = intervalBetween(transactionMetric.requestStartDate, transactionMetric.responseStartDate)
        let total = intervalBetween(transactionMetric.fetchStartDate, transactionMetric.responseEndDate)
            ?? max(0, endDate.timeIntervalSince(startDate))

        return TimingMetrics(
            startDate: startDate,
            endDate: endDate,
            duration: total,
            dnsDuration: dns,
            tlsDuration: tls,
            ttfbDuration: ttfb,
            phases: timingPhases(for: transactionMetric)
        )
    }

    static func timingPhases(for metric: URLSessionTaskTransactionMetrics) -> [TimingPhase] {
        guard let base = metric.fetchStartDate else {
            return []
        }

        var phases: [TimingPhase] = []
        func append(_ name: String, _ start: Date?, _ end: Date?) {
            guard let start, let end, end >= start else {
                return
            }
            phases.append(TimingPhase(name: name, offset: start.timeIntervalSince(base), duration: end.timeIntervalSince(start)))
        }

        append("DNS", metric.domainLookupStartDate, metric.domainLookupEndDate)
        append("Connect", metric.connectStartDate, metric.secureConnectionStartDate ?? metric.connectEndDate)
        append("TLS", metric.secureConnectionStartDate, metric.secureConnectionEndDate)
        append("Send", metric.requestStartDate, metric.requestEndDate)
        append("Wait", metric.requestEndDate, metric.responseStartDate)
        append("Receive", metric.responseStartDate, metric.responseEndDate)

        if let firstOffset = phases.map(\.offset).min(), firstOffset > 0.001 {
            phases.insert(TimingPhase(name: "Queued", offset: 0, duration: firstOffset), at: 0)
        }
        return phases
    }

    private static func intervalBetween(_ start: Date?, _ end: Date?) -> TimeInterval? {
        guard let start, let end else {
            return nil
        }
        return max(0, end.timeIntervalSince(start))
    }
}
