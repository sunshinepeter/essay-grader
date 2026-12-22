import SwiftUI

struct FSButton: View {
    enum Kind {
        case primary, secondary, danger, ghost, success
    }

    let title: String
    var systemImage: String? = nil
    var kind: Kind = .primary
    var small = false
    var disabled = false
    var fullWidth = false
    let action: () -> Void

    private var foreground: Color {
        switch kind {
        case .primary: return .white
        case .secondary: return FS.primary
        case .danger: return FS.danger
        case .ghost: return FS.text2
        case .success: return FS.success
        }
    }

    private var background: Color {
        switch kind {
        case .primary: return FS.primary
        case .secondary: return FS.primarySoft
        case .danger: return FS.dangerSoft
        case .ghost: return FS.fill
        case .success: return FS.successSoft
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: small ? 10 : 12, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: small ? 12 : 13, weight: kind == .primary ? .semibold : .medium))
            }
            .padding(.horizontal, small ? 10 : 14)
            .padding(.vertical, small ? 6 : 8)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .foregroundStyle(foreground)
            .background(background, in: RoundedRectangle(cornerRadius: small ? 7 : 9, style: .continuous))
            .opacity(disabled ? 0.45 : 1)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }
}

struct Card<Content: View>: View {
    var padding: CGFloat = 18
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(FS.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(FS.border, lineWidth: 0.5)
            )
    }
}

struct PageScroll<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                content()
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(FS.bg)
    }
}

struct StatCard: View {
    let label: String
    let value: String
    var sub: String = ""
    var color: Color = FS.primary

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(label)
                    .font(.system(size: 12))
                    .foregroundStyle(FS.text2)
                Spacer()
                Circle()
                    .fill(color.opacity(0.85))
                    .frame(width: 8, height: 8)
            }
            Text(value)
                .font(.system(size: 25, weight: .bold))
                .foregroundStyle(FS.text)
                .padding(.top, 8)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if !sub.isEmpty {
                Text(sub)
                    .font(.system(size: 11))
                    .foregroundStyle(FS.text3)
                    .padding(.top, 3)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(FS.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(FS.border, lineWidth: 0.5)
        )
    }
}

struct FSBadge: View {
    let text: String
    var foreground: Color = FS.text2
    var background: Color = FS.fill
    var small = false

    var body: some View {
        Text(text)
            .font(.system(size: small ? 10 : 11, weight: .medium))
            .foregroundStyle(foreground)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(background, in: Capsule())
            .lineLimit(1)
    }
}

struct RoleBadge: View {
    let role: String
    var body: some View {
        if role == "admin" {
            FSBadge(text: "管理员", foreground: FS.primary, background: FS.primarySoft)
        } else {
            FSBadge(text: "教师", foreground: FS.text2, background: FS.fill)
        }
    }
}

struct StatusBadge: View {
    let status: String
    var body: some View {
        switch status {
        case "active":
            FSBadge(text: "正常", foreground: FS.success, background: FS.successSoft)
        case "pending":
            FSBadge(text: "待审核", foreground: FS.warning, background: FS.warningSoft)
        case "rejected":
            FSBadge(text: "已拒绝", foreground: FS.danger, background: FS.dangerSoft)
        case "disabled":
            FSBadge(text: "已停用", foreground: FS.text2, background: FS.fill)
        default:
            FSBadge(text: status.isEmpty ? "未知" : status)
        }
    }
}

struct KVItem: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(FS.text2)
            Text(value)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(FS.text)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(FS.fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct LabeledField<Content: View>: View {
    let title: String
    var hint: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(FS.text2)
            content()
            if let hint {
                Text(hint)
                    .font(.system(size: 11))
                    .foregroundStyle(FS.text3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension View {
    func fsField() -> some View {
        self
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .foregroundStyle(FS.text)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(FS.fill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(FS.border, lineWidth: 0.5)
            )
    }
}

struct ErrorBanner: View {
    let message: String
    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .padding(.top, 1)
            Text(message)
                .font(.system(size: 12))
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(FS.danger)
        .padding(10)
        .background(FS.dangerSoft, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

struct NoticeBanner: View {
    let message: String
    var body: some View {
        Text(message)
            .font(.system(size: 12))
            .foregroundStyle(Color(hex: 0x2858CC))
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(FS.primarySoft, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

struct LoadingCard: View {
    var text: String = "加载中…"
    var body: some View {
        Card {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(text)
                    .font(.system(size: 13))
                    .foregroundStyle(FS.text2)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
        }
    }
}

struct EmptyRow: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(FS.text3)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 22)
    }
}

struct CardHeader<Trailing: View>: View {
    let title: String
    var desc: String = ""
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(FS.text)
                if !desc.isEmpty {
                    Text(desc)
                        .font(.system(size: 12))
                        .foregroundStyle(FS.text2)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            trailing()
        }
        .padding(.bottom, 10)
    }
}

extension CardHeader where Trailing == EmptyView {
    init(title: String, desc: String = "") {
        self.title = title
        self.desc = desc
        self.trailing = { EmptyView() }
    }
}

struct ConfirmSheet: View {
    let request: ConfirmRequest
    @EnvironmentObject var store: AdminStore
    @State private var typed = ""

    private var typingMismatch: Bool {
        guard let expected = request.typedText else { return false }
        return typed.trimmingCharacters(in: .whitespacesAndNewlines) != expected
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(request.title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(FS.text)
            Text(request.message)
                .font(.system(size: 13))
                .foregroundStyle(FS.text2)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
            if let expected = request.typedText {
                LabeledField(title: "请输入「\(expected)」以确认") {
                    TextField(expected, text: $typed)
                        .fsField()
                }
            }
            HStack(spacing: 10) {
                Spacer()
                FSButton(title: "取消", kind: .ghost) {
                    store.resolveConfirm(false)
                }
                FSButton(
                    title: request.confirmTitle,
                    kind: request.destructive ? .danger : .primary,
                    disabled: typingMismatch
                ) {
                    store.resolveConfirm(true)
                }
            }
            .padding(.top, 4)
        }
        .padding(22)
        .frame(width: 440)
        .background(FS.card)
        .interactiveDismissDisabled()
    }
}

struct ToastBanner: View {
    let message: ToastMessage

    var body: some View {
        Text(message.text)
            .font(.system(size: 13))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(message.kind.color, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .shadow(color: Color.black.opacity(0.18), radius: 12, y: 4)
            .frame(maxWidth: 380, alignment: .leading)
    }
}
