import SwiftUI

// MARK: - Action Kind

private enum RuleActionKind: String, CaseIterable, Identifiable {
    case mock = "Mock"
    case block = "Block"
    case rewriteRequest = "Rewrite Req"
    case rewriteResponse = "Rewrite Res"
    case delay = "Delay"
    case timeout = "Timeout"

    var id: String { rawValue }
}

private struct EditableHeader: Identifiable {
    let id = UUID()
    var key: String
    var value: String
}

// MARK: - Rule Editor View

public struct RuleEditorView: View {
    private let ruleID: UUID
    private let createdAt: Date
    private let isEditingExisting: Bool
    private let ruleStore: RuleStore
    private let onDismiss: () -> Void

    @State private var name: String
    @State private var isEnabled: Bool
    @State private var hostPattern: String
    @State private var pathPattern: String
    @State private var matchMode: RuleMatchMode
    @State private var methodChoice: String
    @State private var actionKind: RuleActionKind

    @State private var statusCodeText: String
    @State private var overrideStatusEnabled: Bool
    @State private var blockCodeText: String
    @State private var blockReason: String
    @State private var delaySeconds: Double
    @State private var timeoutSeconds: Double
    @State private var headers: [EditableHeader]
    @State private var bodyText: String
    @State private var overrideBodyEnabled: Bool
    @State private var rewriteMethodChoice: String
    @State private var formatNotice: String?
    @State private var isHostExpanded: Bool
    @State private var isAdvancedExpanded: Bool
    @State private var isMatchAllConfirmationPresented = false

    private static let methodOptions = ["Any", "GET", "POST", "PUT", "PATCH", "DELETE"]
    private static let statusPresets = [200, 201, 400, 401, 404, 500]
    private static let durationPresets: [Double] = [0.5, 1, 2, 5, 10]
    private static let validStatusRange = 100...599

    public init(
        rule: NetworkRule? = nil,
        isEditingExisting: Bool = false,
        ruleStore: RuleStore = NetScope.shared.ruleStore,
        onDismiss: @escaping () -> Void
    ) {
        self.ruleID = rule?.id ?? UUID()
        self.createdAt = rule?.createdAt ?? Date()
        self.isEditingExisting = isEditingExisting
        self.ruleStore = ruleStore
        self.onDismiss = onDismiss

        let initialHost = rule?.matcher.hostPattern ?? ""
        let initialMatchMode = rule?.matcher.matchMode ?? .contains

        _name = State(initialValue: rule?.name ?? "")
        _isEnabled = State(initialValue: rule?.isEnabled ?? true)
        _hostPattern = State(initialValue: initialHost)
        _pathPattern = State(initialValue: rule?.matcher.pathPattern ?? "")
        _matchMode = State(initialValue: initialMatchMode)
        _methodChoice = State(initialValue: rule?.matcher.method?.uppercased() ?? "Any")
        _isHostExpanded = State(initialValue: !initialHost.isEmpty || initialMatchMode != .contains)

        var initialKind: RuleActionKind = .mock
        var initialStatus = "200"
        var initialOverrideStatus = false
        var initialBlockCode = "403"
        var initialBlockReason = "Blocked by NetScope"
        var initialDelay: Double = 0
        var initialTimeout: Double = 3
        var initialHeaders: [EditableHeader] = []
        var initialBody = ""
        var initialOverrideBody = false
        var initialRewriteMethod = "Any"
        var expandAdvanced = false

        if let action = rule?.action {
            switch action {
            case .mock(let statusCode, let headerMap, let body, let delay):
                initialKind = .mock
                initialStatus = "\(statusCode)"
                initialHeaders = headerMap.sorted { $0.key < $1.key }.map { EditableHeader(key: $0.key, value: $0.value) }
                initialBody = body
                initialDelay = delay
                expandAdvanced = delay > 0 || !headerMap.isEmpty
            case .block(let code, let reason):
                initialKind = .block
                initialBlockCode = "\(code)"
                initialBlockReason = reason
            case .rewriteRequest(let headerMap, let body, let method, let delay):
                initialKind = .rewriteRequest
                initialHeaders = headerMap.sorted { $0.key < $1.key }.map { EditableHeader(key: $0.key, value: $0.value) }
                if let body {
                    initialBody = body
                    initialOverrideBody = true
                }
                if let method, !method.isEmpty {
                    initialRewriteMethod = method.uppercased()
                }
                initialDelay = delay
                expandAdvanced = delay > 0 || !headerMap.isEmpty
            case .rewriteResponse(let statusCode, let headerMap, let body, let delay):
                initialKind = .rewriteResponse
                if let statusCode {
                    initialStatus = "\(statusCode)"
                    initialOverrideStatus = true
                }
                initialHeaders = headerMap.sorted { $0.key < $1.key }.map { EditableHeader(key: $0.key, value: $0.value) }
                if let body {
                    initialBody = body
                    initialOverrideBody = true
                }
                initialDelay = delay
                expandAdvanced = delay > 0 || !headerMap.isEmpty
            case .delay(let seconds):
                initialKind = .delay
                initialDelay = seconds
            case .timeout(let afterSeconds):
                initialKind = .timeout
                initialTimeout = afterSeconds
            }
        } else {
            initialHeaders = [EditableHeader(key: "Content-Type", value: "application/json")]
            initialBody = "{\n  \"ok\" : true\n}"
        }

        _actionKind = State(initialValue: initialKind)
        _statusCodeText = State(initialValue: initialStatus)
        _overrideStatusEnabled = State(initialValue: initialOverrideStatus)
        _blockCodeText = State(initialValue: initialBlockCode)
        _blockReason = State(initialValue: initialBlockReason)
        _delaySeconds = State(initialValue: initialDelay)
        _timeoutSeconds = State(initialValue: initialTimeout)
        _headers = State(initialValue: initialHeaders)
        _bodyText = State(initialValue: initialBody)
        _overrideBodyEnabled = State(initialValue: initialOverrideBody)
        _rewriteMethodChoice = State(initialValue: initialRewriteMethod)
        _isAdvancedExpanded = State(initialValue: expandAdvanced)
    }

    public var body: some View {
        if #available(iOS 16.0, macOS 13.0, *) {
            NavigationStack {
                editorForm
            }
        } else {
            #if os(iOS)
            NavigationView {
                editorForm
            }
            .navigationViewStyle(.stack)
            #else
            NavigationView {
                editorForm
            }
            #endif
        }
    }

    private var editorForm: some View {
        Form {
            Section("Rule") {
                TextField("Rule name", text: $name)
                Toggle("Enabled", isOn: $isEnabled)
            }

            Section {
                TextField("Path (e.g. /v1/users)", text: $pathPattern)
                    .disableAutocorrection(true)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif

                Picker("Method", selection: $methodChoice) {
                    ForEach(Self.methodOptions, id: \.self) { option in
                        Text(option).tag(option)
                    }
                }

                DisclosureGroup("Host & Match Mode", isExpanded: $isHostExpanded) {
                    TextField("Host (e.g. api.example.com)", text: $hostPattern)
                        .disableAutocorrection(true)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        #endif

                    Picker("Path Match", selection: $matchMode) {
                        ForEach(RuleMatchMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                }
            } header: {
                Text("Match Request")
            } footer: {
                if isMatcherEmpty {
                    Label("No path, host or method set. This rule will apply to every request.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundColor(.orange)
                }
            }

            Section("Action") {
                Picker("Type", selection: $actionKind) {
                    ForEach(RuleActionKind.allCases) { kind in
                        Text(kind.rawValue).tag(kind)
                    }
                }
            }

            actionConfigurationSections
        }
        .navigationTitle(isEditingExisting ? "Edit Rule" : "New Rule")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", action: onDismiss)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    if isMatcherEmpty {
                        isMatchAllConfirmationPresented = true
                    } else {
                        saveRule()
                    }
                }
                .disabled(!isStatusInputValid)
            }
        }
        .confirmationDialog(
            "Apply to all requests?",
            isPresented: $isMatchAllConfirmationPresented,
            titleVisibility: .visible
        ) {
            Button("Save Anyway", role: .destructive, action: saveRule)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This rule has no path, host or method filter, so every captured request will be affected.")
        }
    }

    private var isMatcherEmpty: Bool {
        hostPattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && pathPattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && methodChoice == "Any"
    }

    private var isStatusInputValid: Bool {
        switch actionKind {
        case .mock:
            return Self.isValidStatusCode(statusCodeText)
        case .block:
            return Self.isValidStatusCode(blockCodeText)
        case .rewriteResponse:
            return !overrideStatusEnabled || Self.isValidStatusCode(statusCodeText)
        case .rewriteRequest, .delay, .timeout:
            return true
        }
    }

    private static func isValidStatusCode(_ text: String) -> Bool {
        guard let code = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return false
        }
        return validStatusRange.contains(code)
    }

    @ViewBuilder
    private var actionConfigurationSections: some View {
        switch actionKind {
        case .mock:
            Section("Mock Response") {
                statusPresetRow
                statusCodeField(title: "Status Code", binding: $statusCodeText)
            }
            bodyEditorSection(title: "Response Body")
            advancedSection(includeDelayLabel: "Response Delay")

        case .block:
            Section("Block Settings") {
                statusCodeField(title: "Error Code", binding: $blockCodeText)
                TextField("Reason message", text: $blockReason)
            }

        case .rewriteRequest:
            Section("Request Rewrite") {
                Picker("Override Method", selection: $rewriteMethodChoice) {
                    ForEach(Self.methodOptions, id: \.self) { option in
                        Text(option).tag(option)
                    }
                }
                Toggle("Override Body", isOn: $overrideBodyEnabled)
                if overrideBodyEnabled {
                    bodyEditorContent
                }
            }
            advancedSection(includeDelayLabel: "Add Delay")

        case .rewriteResponse:
            Section("Response Rewrite") {
                Toggle("Override Status Code", isOn: $overrideStatusEnabled)
                if overrideStatusEnabled {
                    statusPresetRow
                    statusCodeField(title: "Status Code", binding: $statusCodeText)
                }
                Toggle("Override Body", isOn: $overrideBodyEnabled)
                if overrideBodyEnabled {
                    bodyEditorContent
                }
            }
            advancedSection(includeDelayLabel: "Add Delay")

        case .delay:
            Section("Delay Duration") {
                durationPresetRow(target: $delaySeconds)
                delayControl(label: "Wait", value: $delaySeconds, maxValue: 15)
            }

        case .timeout:
            Section("Timeout Duration") {
                durationPresetRow(target: $timeoutSeconds)
                delayControl(label: "Timeout After", value: $timeoutSeconds, maxValue: 15)
            }
        }
    }

    private func advancedSection(includeDelayLabel: String) -> some View {
        Section {
            DisclosureGroup("Advanced (Headers & Delay)", isExpanded: $isAdvancedExpanded) {
                delayControl(label: includeDelayLabel, value: $delaySeconds, maxValue: 10)

                ForEach($headers) { $header in
                    HStack(spacing: 8) {
                        TextField("Key", text: $header.key)
                            .disableAutocorrection(true)
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                        TextField("Value", text: $header.value)
                            .disableAutocorrection(true)
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                        Button {
                            headers.removeAll { $0.id == header.id }
                        } label: {
                            Image(systemName: "minus.circle.fill")
                                .foregroundColor(.red)
                        }
                        .buttonStyle(.plain)
                    }
                }

                Button {
                    headers.append(EditableHeader(key: "", value: ""))
                } label: {
                    Label("Add Header", systemImage: "plus.circle")
                }
            }
        }
    }

    private var statusPresetRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Self.statusPresets, id: \.self) { code in
                    let isSelected = statusCodeText == "\(code)"
                    Button {
                        statusCodeText = "\(code)"
                    } label: {
                        Text("\(code)")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(isSelected ? .white : .primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(isSelected ? Color.accentColor : Color.secondary.opacity(0.14))
                            .cornerRadius(8)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func durationPresetRow(target: Binding<Double>) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Self.durationPresets, id: \.self) { seconds in
                    let isSelected = abs(target.wrappedValue - seconds) < 0.01
                    Button {
                        target.wrappedValue = seconds
                    } label: {
                        Text(TimingMetrics.format(seconds))
                            .font(.caption.weight(.semibold))
                            .foregroundColor(isSelected ? .white : .primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(isSelected ? Color.accentColor : Color.secondary.opacity(0.14))
                            .cornerRadius(8)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func statusCodeField(title: String, binding: Binding<String>) -> some View {
        let isValid = Self.isValidStatusCode(binding.wrappedValue)
        return VStack(alignment: .trailing, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                TextField(title, text: binding)
                    .multilineTextAlignment(.trailing)
                    .foregroundColor(isValid ? .primary : .red)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                    .frame(width: 100)
            }
            if !isValid {
                Text("Enter a status code between 100 and 599")
                    .font(.caption)
                    .foregroundColor(.red)
            }
        }
    }

    private func delayControl(label: String, value: Binding<Double>, maxValue: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(label)
                Spacer()
                Text(value.wrappedValue <= 0 ? "0 ms" : TimingMetrics.format(value.wrappedValue))
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)
                    .monospacedDigit()
            }
            Slider(value: value, in: 0...maxValue, step: 0.5)
        }
    }

    private func bodyEditorSection(title: String) -> some View {
        Section(title) {
            bodyEditorContent
        }
    }

    private var bodyEditorContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if let formatNotice {
                    Text(formatNotice)
                        .font(.caption)
                        .foregroundColor(.orange)
                }
                Spacer()
                Button("Format JSON") {
                    if let formatted = JSONPrettyPrinter.format(Data(bodyText.utf8)) {
                        bodyText = formatted
                        formatNotice = nil
                    } else {
                        formatNotice = "Invalid JSON"
                    }
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.plain)
                .foregroundColor(.accentColor)
            }

            TextEditor(text: $bodyText)
                .font(.system(.caption, design: .monospaced))
                .disableAutocorrection(true)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .frame(minHeight: 160)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.secondary.opacity(0.25), lineWidth: 0.5)
                )
        }
        .padding(.vertical, 4)
    }

    private func saveRule() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPath = pathPattern.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackName = trimmedPath.isEmpty
            ? "\(actionKind.rawValue) Rule"
            : "\(actionKind.rawValue) \(trimmedPath)"

        let matcher = RuleMatcher(
            hostPattern: hostPattern.trimmingCharacters(in: .whitespacesAndNewlines),
            pathPattern: trimmedPath,
            matchMode: matchMode,
            method: methodChoice == "Any" ? nil : methodChoice
        )

        var headerMap: [String: String] = [:]
        for header in headers {
            let key = header.key.trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty {
                headerMap[key] = header.value
            }
        }

        let action: RuleAction
        switch actionKind {
        case .mock:
            let code = Int(statusCodeText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 200
            action = .mock(
                statusCode: code,
                headers: headerMap,
                bodyText: bodyText,
                delaySeconds: delaySeconds
            )
        case .block:
            let code = Int(blockCodeText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 403
            action = .block(
                code: code,
                reason: blockReason.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        case .rewriteRequest:
            action = .rewriteRequest(
                headers: headerMap,
                bodyText: overrideBodyEnabled ? bodyText : nil,
                method: rewriteMethodChoice == "Any" ? nil : rewriteMethodChoice,
                delaySeconds: delaySeconds
            )
        case .rewriteResponse:
            let code = overrideStatusEnabled ? Int(statusCodeText.trimmingCharacters(in: .whitespacesAndNewlines)) : nil
            action = .rewriteResponse(
                statusCode: code,
                headers: headerMap,
                bodyText: overrideBodyEnabled ? bodyText : nil,
                delaySeconds: delaySeconds
            )
        case .delay:
            action = .delay(seconds: delaySeconds)
        case .timeout:
            action = .timeout(afterSeconds: timeoutSeconds)
        }

        let rule = NetworkRule(
            id: ruleID,
            name: trimmedName.isEmpty ? fallbackName : trimmedName,
            isEnabled: isEnabled,
            matcher: matcher,
            action: action,
            createdAt: createdAt
        )

        if isEditingExisting {
            ruleStore.update(rule)
        } else {
            ruleStore.add(rule)
        }
        onDismiss()
    }
}
