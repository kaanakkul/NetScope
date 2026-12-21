import SwiftUI

// MARK: - Transaction Row

public struct TransactionRowView: View {
    public let transaction: NetworkTransaction
    @ScaledMetric(relativeTo: .caption2) private var statusColumnWidth: CGFloat = 40

    public init(transaction: NetworkTransaction) {
        self.transaction = transaction
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 10) {
            statusColumn
                .frame(minWidth: statusColumnWidth)

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .center, spacing: 4) {
                    Text(transaction.request.path)
                        .font(.footnote.weight(.medium))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: 4)

                    if transaction.isMocked {
                        miniTag(title: "MOCK")
                    } else if transaction.isModified {
                        miniTag(title: "MOD")
                    }
                }

                HStack(spacing: 6) {
                    Text(transaction.request.method)
                        .font(.caption2.weight(.bold))
                        .foregroundColor(NetScopeTheme.methodColor(transaction.request.method))

                    if !transaction.request.host.isEmpty {
                        Text(transaction.request.host)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .layoutPriority(-1)
                    }

                    if let formattedDuration = transaction.metrics.formattedDuration {
                        Text("·")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        Text(formattedDuration)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .monospacedDigit()
                    }

                    Spacer(minLength: 4)

                    Text(formattedTime)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityDescription)
    }

    private var accessibilityDescription: String {
        var parts = [transaction.request.method, transaction.request.path]
        switch transaction.state {
        case .pending:
            parts.append("pending")
        case .blocked:
            parts.append("blocked")
        case .failed:
            parts.append(transaction.didTimeout ? "timed out" : "failed")
        case .completed:
            if let code = transaction.response?.statusCode {
                parts.append("status \(code)")
            }
        }
        if transaction.isMocked {
            parts.append("mocked")
        }
        if let duration = transaction.metrics.formattedDuration {
            parts.append(duration)
        }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder
    private var statusColumn: some View {
        switch transaction.state {
        case .pending:
            ProgressView()
                .controlSize(.mini)
                .frame(minWidth: statusColumnWidth, minHeight: 22)
        case .blocked:
            statusPill(title: "BLK")
        case .failed:
            statusPill(title: transaction.didTimeout ? "TMO" : "ERR")
        case .completed:
            if let statusCode = transaction.response?.statusCode, statusCode > 0 {
                statusPill(title: "\(statusCode)")
            } else {
                statusPill(title: "OK")
            }
        }
    }

    private func statusPill(title: String) -> some View {
        NetScopePill(
            title: title,
            color: NetScopeTheme.statusColor(for: transaction),
            font: .caption2.weight(.semibold),
            minWidth: statusColumnWidth
        )
    }

    private func miniTag(title: String) -> some View {
        Text(title)
            .font(.caption2.weight(.medium))
            .foregroundColor(.secondary)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(Color.secondary.opacity(0.35), lineWidth: 0.5)
            )
    }

    private var formattedTime: String {
        Self.timeFormatter.string(from: transaction.request.timestamp)
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
}
