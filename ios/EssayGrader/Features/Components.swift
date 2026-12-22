import SwiftUI
import UIKit

struct ShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

func severityColor(_ severity: String) -> Color {
    switch severity {
    case "error": return FS.danger
    case "warning": return FS.warning
    default: return FS.primary
    }
}

func severityLabel(_ severity: String) -> String {
    switch severity {
    case "error": return "错误"
    case "warning": return "提醒"
    default: return "建议"
    }
}

func submissionStatusColor(_ status: String) -> Color {
    switch status {
    case "pending": return FS.gray
    case "ocr_done": return FS.primary
    case "correcting": return FS.warning
    case "corrected": return FS.purple
    case "reviewed": return FS.success
    case "archived": return FS.textSecondary
    default: return FS.gray
    }
}

func annotationStatusLabel(_ status: String) -> String {
    switch status {
    case "pending": return "待处理"
    case "accepted": return "已采纳"
    case "rejected": return "已忽略"
    case "edited": return "已修改"
    default: return status
    }
}

func fmtScore(_ v: Double) -> String {
    if v == v.rounded() { return String(Int(v)) }
    return String(format: "%.1f", v)
}

struct StatusChip: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
            .foregroundStyle(color)
            .lineLimit(1)
    }
}

struct SectionCard<Content: View>: View {
    let title: String
    let subtitle: String?
    let icon: String?
    let content: Content

    init(_ title: String, subtitle: String? = nil, icon: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                if let icon {
                    FeishuIconBadge(icon: icon, color: FS.primary, size: 28)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(FS.textPrimary)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(FS.textSecondary)
                    }
                }
            }
            content
        }
        .feishuCard()
    }
}

struct BarRow: View {
    let label: String
    let value: Double
    let maxValue: Double
    let valueText: String
    let color: Color

    var body: some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(FS.textSecondary)
                .lineLimit(1)
                .frame(width: 88, alignment: .leading)
            FeishuProgressBar(value: value, maxValue: maxValue, color: color, height: 8)
            Text(valueText)
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(FS.textSecondary)
                .frame(width: 48, alignment: .trailing)
        }
    }
}

struct MetricCard: View {
    let title: String
    let value: String
    let subtitle: String?
    let icon: String
    let color: Color

    init(title: String, value: String, subtitle: String? = nil, icon: String = "chart.bar.fill", color: Color = FS.primary) {
        self.title = title
        self.value = value
        self.subtitle = subtitle
        self.icon = icon
        self.color = color
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                FeishuIconBadge(icon: icon, color: color, size: 28)
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(FS.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Text(value)
                .font(.system(size: 26, weight: .bold).monospacedDigit())
                .foregroundStyle(FS.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.55)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(FS.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .feishuCard(padding: 0)
    }
}

struct SubmissionRow: View {
    let sub: Submission

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(sub.studentName.isEmpty ? "未填写姓名" : sub.studentName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(FS.textPrimary)
                if !sub.studentNo.isEmpty {
                    Text(sub.studentNo)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(FS.textSecondary)
                }
                Spacer()
                StatusChip(text: sub.statusLabel, color: submissionStatusColor(sub.status))
            }
            Text(sub.displayText.isEmpty ? "（暂无文本）" : sub.displayText)
                .font(.footnote)
                .foregroundStyle(FS.textSecondary)
                .lineLimit(2)
        }
        .padding(.vertical, 2)
    }
}

struct ErrorBanner: View {
    let message: String
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .padding(.top, 1)
            Text(message)
                .font(.footnote)
                .lineSpacing(2)
            Spacer(minLength: 0)
        }
        .foregroundStyle(FS.danger)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(FS.dangerSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct WarningBanner: View {
    let message: String
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14, weight: .semibold))
                .padding(.top, 1)
            Text(message)
                .font(.footnote)
                .lineSpacing(2)
            Spacer(minLength: 0)
        }
        .foregroundStyle(FS.warning)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(FS.warningSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

extension UIImage {
    func resized(maxDimension: CGFloat) -> UIImage {
        let maxSide = max(size.width, size.height)
        guard maxSide > maxDimension, maxSide > 0 else { return self }
        let scale = maxDimension / maxSide
        let newSize = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: newSize, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: newSize))
        }
    }
}
