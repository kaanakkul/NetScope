import SwiftUI

// MARK: - Transaction Row

public struct TransactionRowView: View {
    public let transaction: NetworkTransaction
    @ScaledMetric(relativeTo: .footnote) private var statusBadgeWidth: CGFloat = 48
    @ScaledMetric(relativeTo: .footnote) private var statusBadgeHeight: CGFloat = 34

    public init(transaction: NetworkTransaction) {
        self.transaction = transaction
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 12) {
            statusBadge

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(transaction.request.path.wrappablePath)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.primary)
                        .lineLimit(NetScopeTheme.pathLineLimit)
                        .truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)

                    if transaction.isMocked {
                        tag(title: "MOCK", color: .purple)
                    } else if transaction.isModified {
                        tag(title: "MOD", color: .indigo)
                    }
                }

                HStack(spacing: 6) {
                    Text(transaction.request.method)
                        .font(.caption.weight(.bold))
                        .foregroundColor(NetScopeTheme.methodColor(transaction.request.method))

                    if !transaction.request.host.isEmpty {
                        Text(transaction.request.host)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    Spacer(minLength: 8)

                    HStack(spacing: 6) {
                        Text(transaction.metrics.formattedDuration ?? "—")
                            .font(.caption.weight(.medium))
                            .foregroundColor(durationColor)
                        Text(formattedTime)
                            .font(.caption2)
                            .foregroundColor(.secondary.opacity(0.7))
                    }
                    .monospacedDigit()
                    .fixedSize()
                }
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityDescription)
    }

    private var durationColor: Color {
        guard let duration = transaction.metrics.duration else {
            return .secondary
        }
        return duration >= 1 ? .orange : .secondary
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
    private var statusBadge: some View {
        let color = NetScopeTheme.statusColor(for: transaction)
        ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(color.opacity(0.14))
            switch transaction.state {
            case .pending:
                ProgressView()
                    .controlSize(.small)
            case .blocked:
                badgeText("BLK", color: color)
            case .failed:
                badgeText(transaction.didTimeout ? "TMO" : "ERR", color: color)
            case .completed:
                if let statusCode = transaction.response?.statusCode, statusCode > 0 {
                    badgeText("\(statusCode)", color: color)
                } else {
                    badgeText("OK", color: color)
                }
            }
        }
        .frame(width: statusBadgeWidth, height: statusBadgeHeight)
    }

    private func badgeText(_ title: String, color: Color) -> some View {
        Text(title)
            .font(.system(.footnote, design: .rounded).weight(.bold))
            .foregroundColor(color)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }

    private func tag(title: String, color: Color) -> some View {
        Text(title)
            .font(.system(size: 9, weight: .bold, design: .rounded))
            .foregroundColor(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.15)))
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
