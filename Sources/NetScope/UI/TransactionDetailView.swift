import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - Detail Tabs

private enum DetailTab: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case request = "Request"
    case response = "Response"

    var id: String { rawValue }
}

private struct DetailRuleSheet: Identifiable {
    let id = UUID()
    let rule: NetworkRule
}

// MARK: - Transaction Detail View

public struct TransactionDetailView: View {
    private let initialTransaction: NetworkTransaction
    @ObservedObject private var store: NetworkTransactionStore
    private let ruleStore: RuleStore
    private let preferredScheme: ColorScheme?

    public init(
        transaction: NetworkTransaction,
        store: NetworkTransactionStore = NetScope.shared.store,
        ruleStore: RuleStore = NetScope.shared.ruleStore,
        preferredScheme: ColorScheme? = nil
    ) {
        self.initialTransaction = transaction
        self.store = store
        self.ruleStore = ruleStore
        self.preferredScheme = preferredScheme
    }

    public var transaction: NetworkTransaction {
        store.transactions.first { $0.id == initialTransaction.id } ?? initialTransaction
    }

    public var body: some View {
        TransactionDetailContent(
            transaction: transaction,
            ruleStore: ruleStore,
            preferredScheme: preferredScheme
        )
        .equatable()
    }
}

// MARK: - Body Rendering

private struct BodyLine: Identifiable {
    let id: Int
    let number: Int?
    let text: AttributedString
    let plain: String
}

private final class BodyRenderCache {
    struct Entry {
        let data: Data?
        let isPretty: Bool
        let formatted: JSONPrettyPrinter.FormattedBody?
        let fullText: String
        let lines: [BodyLine]
    }

    private static let maxChunkLength = 1_000
    private var entries: [String: Entry] = [:]

    func entry(slot: String, data: Data?, prettyPreferred: Bool) -> Entry {
        if let cached = entries[slot], cached.isPretty == prettyPreferred, cached.data == data {
            return cached
        }

        let formatted = JSONPrettyPrinter.displayBody(for: data)
        let fullText: String
        let shouldHighlight: Bool
        if let formatted {
            if formatted.isPrettyJSON && !prettyPreferred, let data, let raw = String(data: data, encoding: .utf8) {
                fullText = raw
                shouldHighlight = false
            } else {
                fullText = formatted.text
                shouldHighlight = formatted.isPrettyJSON && prettyPreferred
            }
        } else {
            fullText = ""
            shouldHighlight = false
        }

        let entry = Entry(
            data: data,
            isPretty: prettyPreferred,
            formatted: formatted,
            fullText: fullText,
            lines: formatted == nil ? [] : Self.makeLines(fullText, highlight: shouldHighlight)
        )
        entries[slot] = entry
        return entry
    }

    private static func makeLines(_ text: String, highlight: Bool) -> [BodyLine] {
        var result: [BodyLine] = []
        var nextID = 0
        let rawLines = text.split(separator: "\n", omittingEmptySubsequences: false)
        for (lineIndex, rawLine) in rawLines.enumerated() {
            var chunkStart = rawLine.startIndex
            var isFirstChunk = true
            repeat {
                let chunkEnd = rawLine.index(chunkStart, offsetBy: maxChunkLength, limitedBy: rawLine.endIndex) ?? rawLine.endIndex
                let plain = String(rawLine[chunkStart..<chunkEnd])
                result.append(
                    BodyLine(
                        id: nextID,
                        number: isFirstChunk ? lineIndex + 1 : nil,
                        text: highlight ? JSONPrettyPrinter.highlightedJSON(plain) : AttributedString(plain),
                        plain: plain
                    )
                )
                nextID += 1
                isFirstChunk = false
                chunkStart = chunkEnd
            } while chunkStart < rawLine.endIndex
        }
        return result
    }
}

// MARK: - Transaction Detail Content

private struct TransactionDetailContent: View, Equatable {
    let transaction: NetworkTransaction
    let ruleStore: RuleStore
    let preferredScheme: ColorScheme?

    nonisolated static func == (lhs: TransactionDetailContent, rhs: TransactionDetailContent) -> Bool {
        lhs.transaction == rhs.transaction && lhs.preferredScheme == rhs.preferredScheme
    }

    @State private var renderCache = BodyRenderCache()
    @State private var selectedTab: DetailTab = .overview
    @State private var showPrettyJSON = true
    @State private var isHeadersExpanded = false
    @State private var isBodySearchVisible = false
    @State private var bodySearchText = ""
    @State private var currentMatchIndex = 0
    @State private var copiedIndicator: String?
    @State private var ruleSheet: DetailRuleSheet?

    private var curlString: String {
        CURLBuilder.build(
            from: transaction,
            redactedHeaders: NetScope.shared.configuration.redactedHeaderNames
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Section", selection: $selectedTab) {
                ForEach(DetailTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            switch selectedTab {
            case .overview:
                overviewContent
            case .request:
                bodyAndHeadersContent(
                    slot: "request",
                    headers: transaction.request.headers,
                    body: transaction.request.body,
                    emptyTitle: "No Request Body"
                )
            case .response:
                if let response = transaction.response {
                    bodyAndHeadersContent(
                        slot: "response",
                        headers: response.headers,
                        body: response.body,
                        emptyTitle: "No Response Body"
                    )
                } else {
                    emptySectionView(
                        icon: transaction.state == .failed || transaction.state == .blocked
                            ? "exclamationmark.triangle"
                            : "clock",
                        title: transaction.error?.localizedDescription ?? "No Response Received"
                    )
                }
            }
        }
        .navigationTitle(transaction.request.path)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                Button {
                    copyToClipboard(curlString, label: "cURL copied")
                } label: {
                    Label("Copy cURL", systemImage: "terminal")
                }

                if #available(iOS 16.0, macOS 13.0, *) {
                    ShareLink(item: curlString) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
        .sheet(item: $ruleSheet) { sheet in
            RuleEditorView(
                rule: sheet.rule,
                isEditingExisting: false,
                ruleStore: ruleStore
            ) {
                ruleSheet = nil
            }
            .preferredColorScheme(preferredScheme)
        }
        .netScopeToast($copiedIndicator)
    }

    private var overviewContent: some View {
        List {
            Section {
                summaryCard
            }

            Section {
                quickActionsRow
            }

            if hasTimingMetrics {
                Section("Timing") {
                    timingBarsContent
                }
            }

            if let error = transaction.error {
                Section("Error") {
                    detailRow(title: "Domain", value: error.domain)
                    detailRow(title: "Code", value: "\(error.code)")
                    detailRow(title: "Message", value: error.localizedDescription, selectable: true)
                }
            }

            let queryItems = transaction.request.queryItems
            if !queryItems.isEmpty {
                Section("Query Parameters") {
                    ForEach(Array(queryItems.enumerated()), id: \.offset) { _, item in
                        detailRow(title: item.name, value: item.value ?? "", selectable: true)
                    }
                }
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #endif
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                heroStatusPill
                Text(transaction.request.method)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(NetScopeTheme.methodColor(transaction.request.method))

                if transaction.isMocked {
                    summaryPill(title: "MOCK", color: .purple)
                } else if transaction.isModified {
                    summaryPill(title: "MODIFIED", color: .indigo)
                }

                Spacer()

                if let duration = transaction.metrics.formattedDuration {
                    Text(duration)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                }
            }

            HStack(alignment: .top, spacing: 8) {
                Text(transaction.request.url.absoluteString)
                    .font(.caption.weight(.medium))
                    .foregroundColor(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    copyToClipboard(transaction.request.url.absoluteString, label: "URL copied")
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.caption)
                        .foregroundColor(.accentColor)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Copy URL")
            }
            .contextMenu {
                Button {
                    copyToClipboard(transaction.request.url.absoluteString, label: "URL copied")
                } label: {
                    Label("Copy URL", systemImage: "link")
                }
                Button {
                    copyToClipboard(transaction.request.path, label: "Path copied")
                } label: {
                    Label("Copy Path", systemImage: "folder")
                }
                Button {
                    copyToClipboard(curlString, label: "cURL copied")
                } label: {
                    Label("Copy as cURL", systemImage: "terminal")
                }
            }

            if hasCompactMetadata {
                VStack(alignment: .leading, spacing: 6) {
                    if transaction.state != .completed {
                        metadataPair(label: "State", value: transaction.state.rawValue.capitalized)
                    }
                    if let ruleName = transaction.appliedRuleName, !ruleName.isEmpty {
                        metadataPair(label: "Rule", value: ruleName, valueColor: .purple)
                    }
                    if let mimeType = transaction.response?.mimeType, !mimeType.isEmpty {
                        metadataPair(label: "MIME", value: mimeType)
                    }
                }
                .padding(.top, 2)
            }

            HStack(spacing: 12) {
                if transaction.request.bodySize > 0 {
                    Label(
                        ByteCountFormatter.string(fromByteCount: Int64(transaction.request.bodySize), countStyle: .file),
                        systemImage: "arrow.up.circle"
                    )
                    .font(.caption2)
                    .foregroundColor(.secondary)
                }

                if let responseSize = transaction.response?.bodySize, responseSize > 0 {
                    Label(
                        ByteCountFormatter.string(fromByteCount: Int64(responseSize), countStyle: .file),
                        systemImage: "arrow.down.circle"
                    )
                    .font(.caption2)
                    .foregroundColor(.secondary)
                }

                Spacer()
            }
        }
        .padding(.vertical, 4)
    }

    private var hasCompactMetadata: Bool {
        if transaction.state != .completed {
            return true
        }
        if let ruleName = transaction.appliedRuleName, !ruleName.isEmpty {
            return true
        }
        if let mimeType = transaction.response?.mimeType, !mimeType.isEmpty {
            return true
        }
        return false
    }

    private func metadataPair(label: String, value: String, valueColor: Color = .primary) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundColor(.secondary)
                .frame(width: 48, alignment: .leading)
            Text(value)
                .font(.caption.weight(.medium))
                .foregroundColor(valueColor)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var heroStatusPill: some View {
        switch transaction.state {
        case .pending:
            summaryPill(title: "PENDING", color: .secondary)
        case .blocked:
            summaryPill(title: "BLOCKED", color: .red)
        case .failed:
            summaryPill(title: transaction.didTimeout ? "TIMEOUT" : "FAILED", color: .red)
        case .completed:
            if let code = transaction.response?.statusCode, code > 0 {
                summaryPill(title: "\(code)", color: NetScopeTheme.statusColor(for: transaction))
            }
        }
    }

    private var quickActionsRow: some View {
        HStack(spacing: 10) {
            if transaction.state != .pending {
                quickActionButton(title: "Mock", icon: "sparkles", iconColor: .purple) {
                    ruleSheet = DetailRuleSheet(rule: NetworkRule.mockFrom(transaction: transaction))
                }
            }

            quickActionButton(title: "Replay", icon: "arrow.clockwise", iconColor: .blue) {
                NetScope.shared.replay(transaction)
                showToast("Replayed request")
            }

            Menu {
                Button {
                    ruleSheet = DetailRuleSheet(rule: NetworkRule.blockFrom(transaction: transaction))
                } label: {
                    Label("Block Endpoint", systemImage: "hand.raised.fill")
                }

                Button {
                    ruleSheet = DetailRuleSheet(rule: NetworkRule.delayFrom(transaction: transaction))
                } label: {
                    Label("Add Delay", systemImage: "tortoise.fill")
                }

                if transaction.state != .pending {
                    Button {
                        ruleSheet = DetailRuleSheet(rule: NetworkRule.rewriteResponseFrom(transaction: transaction))
                    } label: {
                        Label("Rewrite Response", systemImage: "pencil")
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "ellipsis.circle")
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(.secondary)
                    Text("More")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.primary)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Color.secondary.opacity(0.10))
                .cornerRadius(10)
            }
        }
        .padding(.vertical, 4)
    }

    private func quickActionButton(
        title: String,
        icon: String,
        iconColor: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(iconColor)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.primary)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color.secondary.opacity(0.10))
            .cornerRadius(10)
        }
        .buttonStyle(.plain)
    }

    private var timingBarsContent: some View {
        let total = max(transaction.metrics.duration ?? 0, 0.001)
        let phases = transaction.metrics.phases
        return VStack(alignment: .leading, spacing: 10) {
            if phases.isEmpty {
                if let duration = transaction.metrics.duration {
                    waterfallRow(label: "Total", offset: 0, duration: duration, total: total, color: .accentColor)
                }
            } else {
                ForEach(phases) { phase in
                    waterfallRow(
                        label: phase.name,
                        offset: phase.offset,
                        duration: phase.duration,
                        total: total,
                        color: phaseColor(phase.name)
                    )
                }
                Divider()
                HStack {
                    Text("Total")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Text(TimingMetrics.format(total))
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func waterfallRow(
        label: String,
        offset: TimeInterval,
        duration: TimeInterval,
        total: TimeInterval,
        color: Color
    ) -> some View {
        let startRatio = min(1, max(0, offset / total))
        let widthRatio = min(1 - startRatio, max(0, duration / total))
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                    .font(.caption.weight(.medium))
                    .foregroundColor(.secondary)
                Spacer()
                Text(TimingMetrics.format(duration))
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.primary)
                    .monospacedDigit()
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.secondary.opacity(0.12))
                    Capsule()
                        .fill(color)
                        .frame(width: max(4, proxy.size.width * widthRatio))
                        .offset(x: min(proxy.size.width - 4, proxy.size.width * startRatio))
                }
            }
            .frame(height: 6)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label), starts at \(TimingMetrics.format(offset)), takes \(TimingMetrics.format(duration))")
    }

    private func phaseColor(_ name: String) -> Color {
        switch name {
        case "Queued":
            return .secondary
        case "DNS":
            return .teal
        case "Connect":
            return .orange
        case "TLS":
            return .purple
        case "Send":
            return .green
        case "Wait":
            return .gray
        case "Receive":
            return .blue
        default:
            return .accentColor
        }
    }

    private func bodyAndHeadersContent(
        slot: String,
        headers: [String: String],
        body: Data?,
        emptyTitle: String
    ) -> some View {
        let rendered = renderCache.entry(slot: slot, data: body, prettyPreferred: showPrettyJSON)
        let sortedHeaders = headers.sorted { lhs, rhs in
            lhs.key.caseInsensitiveCompare(rhs.key) == .orderedAscending
        }
        let trimmedSearch = bodySearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let matchIDs = trimmedSearch.isEmpty
            ? []
            : rendered.lines.filter { $0.plain.range(of: trimmedSearch, options: .caseInsensitive) != nil }.map(\.id)
        let activeMatchID = matchIDs.isEmpty ? nil : matchIDs[min(currentMatchIndex, matchIDs.count - 1)]

        let tailLines = Array(rendered.lines.suffix(NetScopeTheme.bodyTailLineCount))
        let scrollTarget: (Int) -> Int = { matchID in
            tailLines.contains { $0.id == matchID } ? tailLines.first?.id ?? matchID : matchID
        }

        return ScrollViewReader { proxy in
            List {
                if !sortedHeaders.isEmpty {
                    if rendered.formatted != nil {
                        Section {
                            DisclosureGroup("Headers (\(sortedHeaders.count))", isExpanded: $isHeadersExpanded) {
                                ForEach(sortedHeaders, id: \.key) { key, value in
                                    detailRow(title: key, value: value, selectable: true)
                                }
                            }
                        }
                    } else {
                        Section("Headers (\(sortedHeaders.count))") {
                            ForEach(sortedHeaders, id: \.key) { key, value in
                                detailRow(title: key, value: value, selectable: true)
                            }
                        }
                    }
                }

                Section {
                    if let formatted = rendered.formatted {
                        bodyToolbar(
                            formatted: formatted,
                            fullText: rendered.fullText,
                            trimmedSearch: trimmedSearch,
                            matchIDs: matchIDs
                        )

                        ForEach(rendered.lines.dropLast(NetScopeTheme.bodyTailLineCount)) { line in
                            bodyLineRow(line, query: trimmedSearch, isActiveMatch: line.id == activeMatchID)
                                .bodyRowStyle()
                                .id(line.id)
                        }

                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(tailLines) { line in
                                bodyLineRow(line, query: trimmedSearch, isActiveMatch: line.id == activeMatchID)
                            }
                        }
                        .padding(.bottom, 12)
                        .frame(minHeight: NetScopeTheme.cardCornerRowHeight, alignment: .top)
                        .bodyRowStyle()
                        .id(tailLines.first?.id)
                    } else {
                        Text(emptyTitle)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                } header: {
                    Text("Body")
                }
            }
            #if os(iOS)
            .listStyle(.insetGrouped)
            #endif
            .environment(\.defaultMinListRowHeight, 0)
            .safeAreaInset(edge: .top, spacing: 0) {
                if isBodySearchVisible && rendered.formatted != nil {
                    bodySearchBar(trimmedSearch: trimmedSearch, matchIDs: matchIDs) { matchID in
                        withAnimation {
                            proxy.scrollTo(scrollTarget(matchID), anchor: .center)
                        }
                    }
                }
            }
            .onChange(of: trimmedSearch) { _ in
                currentMatchIndex = 0
                if let first = matchIDs.first {
                    proxy.scrollTo(scrollTarget(first), anchor: .center)
                }
            }
        }
    }

    private func bodyToolbar(
        formatted: JSONPrettyPrinter.FormattedBody,
        fullText: String,
        trimmedSearch: String,
        matchIDs: [Int]
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                if formatted.isPrettyJSON {
                    Toggle("Pretty", isOn: $showPrettyJSON)
                        .font(.caption)
                        .fixedSize()
                }

                Spacer()

                Button {
                    if isBodySearchVisible {
                        bodySearchText = ""
                    }
                    isBodySearchVisible.toggle()
                } label: {
                    Image(systemName: isBodySearchVisible ? "magnifyingglass.circle.fill" : "magnifyingglass")
                        .font(.subheadline)
                }
                .buttonStyle(.plain)
                .foregroundColor(.accentColor)

                Button {
                    copyToClipboard(fullText, label: "Body copied")
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundColor(.accentColor)
            }

            if formatted.isTruncated {
                Text("Body preview is truncated due to size limit.")
                    .font(.caption)
                    .foregroundColor(.orange)
            }
        }
        .padding(.vertical, 4)
    }

    private func bodySearchBar(
        trimmedSearch: String,
        matchIDs: [Int],
        scrollToMatch: @escaping (Int) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundColor(.secondary)
                TextField("Search in body", text: $bodySearchText)
                    .font(.caption)
                    .disableAutocorrection(true)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                if !bodySearchText.isEmpty {
                    Button {
                        bodySearchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.secondary.opacity(0.12))
            .cornerRadius(8)

            if !trimmedSearch.isEmpty {
                HStack(spacing: 12) {
                    if matchIDs.isEmpty {
                        Text("No matches")
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(.red)
                    } else {
                        Text("\(min(currentMatchIndex, matchIDs.count - 1) + 1) of \(matchIDs.count) lines")
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(.accentColor)
                            .monospacedDigit()
                    }

                    Spacer()

                    Button {
                        currentMatchIndex = (currentMatchIndex - 1 + matchIDs.count) % matchIDs.count
                        scrollToMatch(matchIDs[currentMatchIndex])
                    } label: {
                        Image(systemName: "chevron.up")
                    }
                    .buttonStyle(.borderless)
                    .disabled(matchIDs.isEmpty)
                    .accessibilityLabel("Previous match")

                    Button {
                        currentMatchIndex = (currentMatchIndex + 1) % matchIDs.count
                        scrollToMatch(matchIDs[currentMatchIndex])
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .buttonStyle(.borderless)
                    .disabled(matchIDs.isEmpty)
                    .accessibilityLabel("Next match")
                }
                .font(.caption.weight(.semibold))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func bodyLineRow(_ line: BodyLine, query: String, isActiveMatch: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(line.number.map(String.init) ?? "")
                .font(.system(.caption2, design: .monospaced))
                .foregroundColor(.secondary.opacity(0.7))
                .frame(minWidth: 28, alignment: .trailing)
            Text(highlightMatches(in: line.text, query: query, isActive: isActiveMatch))
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 1)
    }

    private func highlightMatches(in text: AttributedString, query: String, isActive: Bool) -> AttributedString {
        guard !query.isEmpty else {
            return text
        }
        var result = text
        var searchStart = result.startIndex
        while searchStart < result.endIndex,
              let range = result[searchStart...].range(of: query, options: .caseInsensitive) {
            result[range].backgroundColor = isActive ? Color.orange.opacity(0.55) : Color.yellow.opacity(0.35)
            searchStart = range.upperBound
        }
        return result
    }

    private func summaryPill(title: String, color: Color) -> some View {
        NetScopePill(title: title, color: color)
    }

    private func emptySectionView(icon: String, title: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.largeTitle)
                .foregroundColor(.secondary)
            Text(title)
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func detailRow(title: String, value: String, selectable: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundColor(.secondary)
            if selectable {
                Text(value)
                    .font(.subheadline)
                    .textSelection(.enabled)
            } else {
                Text(value)
                    .font(.subheadline)
            }
        }
        .padding(.vertical, 2)
    }

    private var hasTimingMetrics: Bool {
        transaction.metrics.duration != nil
            || transaction.metrics.dnsDuration != nil
            || transaction.metrics.tlsDuration != nil
            || transaction.metrics.ttfbDuration != nil
    }

    private func copyToClipboard(_ text: String, label: String) {
        NetScopeClipboard.copy(text)
        showToast(label)
    }

    private func showToast(_ label: String) {
        copiedIndicator = label
    }
}

// MARK: - Body Row Style

private extension View {
    func bodyRowStyle() -> some View {
        listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 12))
            .listRowSeparator(.hidden)
    }
}
