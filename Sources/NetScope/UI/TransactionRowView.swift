import SwiftUI

// MARK: - Transaction Row

public struct TransactionRowView: View {
    public let transaction: NetworkTransaction

    public init(transaction: NetworkTransaction) {
        self.transaction = transaction
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 10) {
            statusColumn
                .frame(width: 38)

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
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(.secondary)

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
    }

    @ViewBuilder
    private var statusColumn: some View {
        switch transaction.state {
        case .pending:
            ProgressView()
                .controlSize(.mini)
                .frame(width: 38, height: 22)
        case .blocked:
            statusPill(title: "BLK", color: .red)
        case .failed:
            statusPill(title: transaction.didTimeout ? "TMO" : "ERR", color: .red)
        case .completed:
            if let statusCode = transaction.response?.statusCode, statusCode > 0 {
                statusPill(title: "\(statusCode)", color: statusColor)
            } else {
                statusPill(title: "OK", color: .secondary)
            }
        }
    }

    private func statusPill(title: String, color: Color) -> some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .foregroundColor(color)
            .monospacedDigit()
            .frame(width: 38, height: 22)
            .background(color.opacity(0.12))
            .cornerRadius(6)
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

    private var formattedTime: String {
        Self.timeFormatter.string(from: transaction.request.timestamp)
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
}
