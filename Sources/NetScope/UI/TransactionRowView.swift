import SwiftUI

// MARK: - Transaction Row

public struct TransactionRowView: View {
    public let transaction: NetworkTransaction

    public init(transaction: NetworkTransaction) {
        self.transaction = transaction
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(accentIndicatorColor)
                .frame(width: 3)
                .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    badgePill(title: transaction.request.method, color: methodColor)
                    statusBadge

                    if transaction.isMocked {
                        badgePill(title: "MOCK", color: .purple)
                    } else if transaction.isModified {
                        badgePill(title: "MODIFIED", color: .indigo)
                    }

                    Spacer()

                    Text(formattedTime)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                }

                Text(transaction.displayPath)
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(.primary)
                    .lineLimit(2)

                HStack(spacing: 8) {
                    if !transaction.request.host.isEmpty {
                        Text(transaction.request.host)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }

                    if let ruleName = transaction.appliedRuleName, !ruleName.isEmpty {
                        Text(ruleName)
                            .font(.caption2.weight(.medium))
                            .foregroundColor(.purple)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.purple.opacity(0.12))
                            .cornerRadius(4)
                            .lineLimit(1)
                    }

                    Spacer()

                    if let formattedDuration = transaction.metrics.formattedDuration {
                        Text(formattedDuration)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .monospacedDigit()
                    }

                    if let responseSize = transaction.response?.bodySize, responseSize > 0 {
                        Text(ByteCountFormatter.string(fromByteCount: Int64(responseSize), countStyle: .file))
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .monospacedDigit()
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch transaction.state {
        case .pending:
            HStack(spacing: 4) {
                ProgressView()
                    .controlSize(.mini)
                Text("Pending")
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(.secondary)
            }
        case .blocked:
            badgePill(title: "BLOCKED", color: .red)
        case .failed:
            badgePill(title: transaction.didTimeout ? "TIMEOUT" : "FAILED", color: .red)
        case .completed:
            if let statusCode = transaction.response?.statusCode, statusCode > 0 {
                Text("\(statusCode)")
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(statusColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(statusColor.opacity(0.15))
                    .cornerRadius(4)
                    .monospacedDigit()
            }
        }
    }

    private func badgePill(title: String, color: Color) -> some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .foregroundColor(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.15))
            .cornerRadius(4)
    }

    private var accentIndicatorColor: Color {
        switch transaction.state {
        case .pending:
            return .secondary
        case .blocked, .failed:
            return .red
        case .completed:
            if transaction.isMocked {
                return .purple
            }
            return statusColor
        }
    }

    private var statusColor: Color {
        guard let category = transaction.response?.statusCategory else {
            return .secondary
        }
        switch category {
        case .informational, .redirection:
            return .blue
        case .success:
            return .green
        case .clientError:
            return .orange
        case .serverError:
            return .red
        case .unknown:
            return .secondary
        }
    }

    private var methodColor: Color {
        switch transaction.request.method {
        case "GET":
            return .blue
        case "POST":
            return .green
        case "PUT", "PATCH":
            return .orange
        case "DELETE":
            return .red
        default:
            return .secondary
        }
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
