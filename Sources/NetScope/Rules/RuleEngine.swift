import Foundation

// MARK: - Rule Evaluation Results

struct RuleRequestEvaluation: Sendable {
    let action: InterceptAction
    let appliedRuleName: String?
    let isModified: Bool
}

struct RuleResponseEvaluation: Sendable {
    let response: ResponseSnapshot
    let delay: TimeInterval
    let appliedRuleName: String?
    let isModified: Bool
}

// MARK: - Rule Engine

enum RuleEngine {
    static func evaluateRequest(
        _ request: RequestSnapshot,
        rules: [NetworkRule],
        throttle: NetworkThrottleProfile
    ) -> RuleRequestEvaluation {
        if throttle == .offline {
            return RuleRequestEvaluation(
                action: .block(code: NSURLErrorNotConnectedToInternet, reason: "Simulated Offline Mode"),
                appliedRuleName: "Offline",
                isModified: true
            )
        }

        if throttle == .timeout {
            return RuleRequestEvaluation(
                action: .timeout(after: 3),
                appliedRuleName: "Always Timeout",
                isModified: true
            )
        }

        var accumulatedMutation: RequestMutation?
        var appliedName: String?
        var wasModified = false
        var workingRequest = request

        for rule in rules where rule.isEnabled && rule.matcher.matches(workingRequest) {
            switch rule.action {
            case .block(let code, let reason):
                return RuleRequestEvaluation(
                    action: .block(code: code, reason: reason),
                    appliedRuleName: rule.name,
                    isModified: true
                )

            case .timeout(let afterSeconds):
                return RuleRequestEvaluation(
                    action: .timeout(after: max(0, afterSeconds)),
                    appliedRuleName: rule.name,
                    isModified: true
                )

            case .mock(let statusCode, let headers, let bodyText, let delaySeconds):
                let bodyData = bodyText.isEmpty ? nil : Data(bodyText.utf8)
                let totalDelay = max(0, delaySeconds) + throttle.latencySeconds
                return RuleRequestEvaluation(
                    action: .mock(
                        MockResponse(
                            statusCode: statusCode,
                            headers: headers,
                            body: bodyData,
                            delay: totalDelay
                        )
                    ),
                    appliedRuleName: rule.name,
                    isModified: true
                )

            case .delay(let seconds):
                var merged = accumulatedMutation ?? RequestMutation()
                merged.delay += max(0, seconds)
                accumulatedMutation = merged
                appliedName = appliedName ?? rule.name

            case .rewriteRequest(let headers, let bodyText, let method, let delaySeconds):
                var merged = accumulatedMutation ?? RequestMutation()
                if let method, !method.isEmpty {
                    merged.method = method.uppercased()
                    wasModified = true
                }
                if !headers.isEmpty {
                    var updatedHeaders = merged.headers ?? workingRequest.headers
                    for (key, value) in headers {
                        updatedHeaders[key] = value
                    }
                    merged.headers = updatedHeaders
                    wasModified = true
                }
                if let bodyText {
                    merged.body = Data(bodyText.utf8)
                    wasModified = true
                }
                if delaySeconds > 0 {
                    merged.delay += delaySeconds
                }
                accumulatedMutation = merged
                appliedName = appliedName ?? rule.name
                workingRequest = RequestSnapshot(
                    url: merged.url ?? workingRequest.url,
                    method: merged.method ?? workingRequest.method,
                    headers: merged.headers ?? workingRequest.headers,
                    body: merged.body ?? workingRequest.body,
                    timestamp: workingRequest.timestamp
                )

            case .rewriteResponse:
                continue
            }
        }

        if throttle.latencySeconds > 0 {
            var merged = accumulatedMutation ?? RequestMutation()
            merged.delay += throttle.latencySeconds
            accumulatedMutation = merged
            if appliedName == nil {
                appliedName = throttle.displayName
            }
        }

        return RuleRequestEvaluation(
            action: .proceed(accumulatedMutation),
            appliedRuleName: appliedName,
            isModified: wasModified
        )
    }

    static func evaluateResponse(
        _ response: ResponseSnapshot,
        for request: RequestSnapshot,
        rules: [NetworkRule],
        throttle: NetworkThrottleProfile
    ) -> RuleResponseEvaluation {
        var workingResponse = response
        var totalDelay: TimeInterval = 0
        var appliedName: String?
        var wasModified = false

        for rule in rules where rule.isEnabled && rule.matcher.matches(request) {
            guard case .rewriteResponse(let statusCode, let headers, let bodyText, let delaySeconds) = rule.action else {
                continue
            }

            let updatedStatus = statusCode ?? workingResponse.statusCode
            var updatedHeaders = workingResponse.headers
            for (key, value) in headers {
                updatedHeaders[key] = value
            }
            let updatedBody: Data?
            if let bodyText {
                updatedBody = Data(bodyText.utf8)
                wasModified = true
            } else {
                updatedBody = workingResponse.body
            }

            if statusCode != nil && statusCode != workingResponse.statusCode {
                wasModified = true
            }
            if !headers.isEmpty {
                wasModified = true
            }

            let updatedMimeType = updatedHeaders.first {
                $0.key.caseInsensitiveCompare("Content-Type") == .orderedSame
            }?.value ?? workingResponse.mimeType

            workingResponse = ResponseSnapshot(
                statusCode: updatedStatus,
                headers: updatedHeaders,
                body: updatedBody,
                bodySize: updatedBody?.count ?? workingResponse.bodySize,
                mimeType: updatedMimeType,
                timestamp: workingResponse.timestamp
            )
            totalDelay += max(0, delaySeconds)
            appliedName = appliedName ?? rule.name
        }

        if let bytesPerSecond = throttle.bytesPerSecond, bytesPerSecond > 0, workingResponse.bodySize > 0 {
            let transferDelay = min(10, Double(workingResponse.bodySize) / Double(bytesPerSecond))
            totalDelay += transferDelay
            if appliedName == nil {
                appliedName = throttle.displayName
            }
        }

        return RuleResponseEvaluation(
            response: workingResponse,
            delay: totalDelay,
            appliedRuleName: appliedName,
            isModified: wasModified
        )
    }
}
