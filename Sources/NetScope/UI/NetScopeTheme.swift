import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - Theme

enum NetScopeTheme {
    static let pathLineLimit = 6
    static let bodyTailLineCount = 3
    static let cardCornerRowHeight: CGFloat = 54

    static func statusColor(for category: StatusCategory?) -> Color {
        switch category {
        case .informational, .redirection:
            return .blue
        case .success:
            return .green
        case .clientError:
            return .orange
        case .serverError:
            return .red
        case .unknown, .none:
            return .secondary
        }
    }

    static func statusColor(for transaction: NetworkTransaction) -> Color {
        switch transaction.state {
        case .blocked, .failed:
            return .red
        case .pending:
            return .secondary
        case .completed:
            return statusColor(for: transaction.response?.statusCategory)
        }
    }

    static var groupedBackground: Color {
        #if canImport(UIKit)
        Color(uiColor: .systemGroupedBackground)
        #else
        Color(nsColor: .windowBackgroundColor)
        #endif
    }

    static func methodColor(_ method: String) -> Color {
        switch method.uppercased() {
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
}

// MARK: - Path Wrapping

extension String {
    var wrappablePath: String {
        replacingOccurrences(of: "([/_-])", with: "$1\u{200B}", options: .regularExpression)
    }
}

// MARK: - Pill

struct NetScopePill: View {
    let title: String
    let color: Color
    var font: Font = .caption.weight(.semibold)
    var minWidth: CGFloat?

    var body: some View {
        Text(title)
            .font(font)
            .foregroundColor(color)
            .monospacedDigit()
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .frame(minWidth: minWidth)
            .background(color.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

// MARK: - Toast

private struct NetScopeToastModifier: ViewModifier {
    @Binding var message: String?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let message {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                        Text(message)
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Color.green))
                    .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
                    .padding(.bottom, 72)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityAddTraits(.isStaticText)
                    .task(id: message) {
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        guard !Task.isCancelled else {
                            return
                        }
                        withAnimation(.easeInOut(duration: 0.2)) {
                            self.message = nil
                        }
                    }
                }
            }
            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: message)
    }
}

extension View {
    func netScopeToast(_ message: Binding<String?>) -> some View {
        modifier(NetScopeToastModifier(message: message))
    }
}

// MARK: - Clipboard

enum NetScopeClipboard {
    static func copy(_ text: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}
