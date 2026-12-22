import SwiftUI
import UIKit

enum FS {
    static let primary = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x5B8CFF) : UIColor(hex: 0x3370FF) })
    static let primarySoft = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x1F2E52) : UIColor(hex: 0xEAF1FF) })
    static let bg = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x111214) : UIColor(hex: 0xF5F6F7) })
    static let card = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x1C1D20) : UIColor(hex: 0xFFFFFF) })
    static let cardAlt = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x25272B) : UIColor(hex: 0xF7F8FA) })
    static let fill = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x2A2C30) : UIColor(hex: 0xF2F3F5) })
    static let textPrimary = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0xF0F1F2) : UIColor(hex: 0x1F2329) })
    static let textSecondary = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0xA6ABB3) : UIColor(hex: 0x646A73) })
    static let textTertiary = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x7D828A) : UIColor(hex: 0x8F959E) })
    static let border = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x34363B) : UIColor(hex: 0xE5E6EB) })
    static let separator = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x2C2E33) : UIColor(hex: 0xEFF0F1) })
    static let success = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x4CD263) : UIColor(hex: 0x17A637) })
    static let successSoft = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x1A3320) : UIColor(hex: 0xE9F7EC) })
    static let warning = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0xFFA940) : UIColor(hex: 0xE67E00) })
    static let warningSoft = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x3A2B17) : UIColor(hex: 0xFFF4E6) })
    static let danger = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0xFF6B66) : UIColor(hex: 0xE5484D) })
    static let dangerSoft = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x3B2020) : UIColor(hex: 0xFEECEC) })
    static let purple = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0xA277FF) : UIColor(hex: 0x7F3BF5) })
    static let cyan = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x3FD0FF) : UIColor(hex: 0x0FB5D6) })
    static let teal = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x3AD9D9) : UIColor(hex: 0x12B5A5) })
    static let gray = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x8F959E) : UIColor(hex: 0x8F959E) })

    static func configureAppearance() {
        let primary = UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x5B8CFF) : UIColor(hex: 0x3370FF) }
        let bg = UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x111214) : UIColor(hex: 0xF5F6F7) }
        let card = UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x1C1D20) : UIColor(hex: 0xFFFFFF) }
        let textPrimary = UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0xF0F1F2) : UIColor(hex: 0x1F2329) }
        let textSecondary = UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0xA6ABB3) : UIColor(hex: 0x646A73) }
        let separator = UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x2C2E33) : UIColor(hex: 0xE8E9EB) }

        let nav = UINavigationBarAppearance()
        nav.configureWithOpaqueBackground()
        nav.backgroundColor = bg
        nav.shadowColor = separator
        nav.titleTextAttributes = [.foregroundColor: textPrimary, .font: UIFont.systemFont(ofSize: 17, weight: .semibold)]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav

        let tab = UITabBarAppearance()
        tab.configureWithOpaqueBackground()
        tab.backgroundColor = card
        tab.shadowColor = separator
        let normalAttrs: [NSAttributedString.Key: Any] = [.foregroundColor: textSecondary, .font: UIFont.systemFont(ofSize: 10, weight: .medium)]
        let selectedAttrs: [NSAttributedString.Key: Any] = [.foregroundColor: primary, .font: UIFont.systemFont(ofSize: 10, weight: .semibold)]
        for item in [tab.stackedLayoutAppearance, tab.inlineLayoutAppearance, tab.compactInlineLayoutAppearance] {
            item.normal.iconColor = textSecondary
            item.normal.titleTextAttributes = normalAttrs
            item.selected.iconColor = primary
            item.selected.titleTextAttributes = selectedAttrs
        }
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab

        let seg = UISegmentedControl.appearance()
        seg.selectedSegmentTintColor = primary
        seg.backgroundColor = .clear
        seg.setTitleTextAttributes([.foregroundColor: UIColor.white, .font: UIFont.systemFont(ofSize: 13, weight: .semibold)], for: .selected)
        seg.setTitleTextAttributes([.foregroundColor: textSecondary, .font: UIFont.systemFont(ofSize: 13, weight: .medium)], for: .normal)

        UITableView.appearance().backgroundColor = .clear
        UICollectionView.appearance().backgroundColor = .clear
    }
}

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}

struct FeishuIconBadge: View {
    let icon: String
    var color: Color = FS.primary
    var size: CGFloat = 36

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: size * 0.44, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
    }
}

struct FeishuDivider: View {
    var body: some View {
        Rectangle()
            .fill(FS.separator)
            .frame(height: 0.5)
    }
}

struct FeishuProgressBar: View {
    let value: Double
    let maxValue: Double
    var color: Color = FS.primary
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(FS.fill)
                Capsule()
                    .fill(color)
                    .frame(width: barWidth(total: geo.size.width))
            }
        }
        .frame(height: height)
    }

    private func barWidth(total: CGFloat) -> CGFloat {
        guard maxValue > 0, value > 0 else { return 0 }
        let frac = min(1.0, max(0.0, value / maxValue))
        return max(height, total * CGFloat(frac))
    }
}

private struct FeishuCardModifier: ViewModifier {
    var padding: CGFloat = 16
    var radius: CGFloat = 12
    var background: Color = FS.card

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(background, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(FS.border.opacity(0.75), lineWidth: 0.5)
            )
    }
}

extension View {
    func feishuCard(padding: CGFloat = 16, radius: CGFloat = 12, background: Color = FS.card) -> some View {
        modifier(FeishuCardModifier(padding: padding, radius: radius, background: background))
    }

    func feishuPage() -> some View {
        background(FS.bg.ignoresSafeArea())
    }

    func feishuFieldBackground(radius: CGFloat = 10) -> some View {
        padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(FS.fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    func feishuFormStyle() -> some View {
        scrollContentBackground(.hidden)
            .background(FS.bg)
            .tint(FS.primary)
    }
}

// MARK: - Button styles

struct FeishuPrimaryButtonStyle: ButtonStyle {
    var height: CGFloat = 44
    var fontSize: CGFloat = 15
    var cornerRadius: CGFloat = 10
    var horizontalPadding: CGFloat = 16

    func makeBody(configuration: Configuration) -> some View {
        FeishuPrimaryBody(configuration: configuration, height: height, fontSize: fontSize, cornerRadius: cornerRadius, horizontalPadding: horizontalPadding)
    }

    private struct FeishuPrimaryBody: View {
        let configuration: ButtonStyleConfiguration
        let height: CGFloat
        let fontSize: CGFloat
        let cornerRadius: CGFloat
        let horizontalPadding: CGFloat
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.system(size: fontSize, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, horizontalPadding)
                .frame(height: height)
                .background(
                    FS.primary.opacity(!isEnabled ? 0.4 : (configuration.isPressed ? 0.82 : 1)),
                    in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                )
        }
    }
}

struct FeishuSecondaryButtonStyle: ButtonStyle {
    var height: CGFloat = 40
    var fontSize: CGFloat = 14
    var cornerRadius: CGFloat = 10
    var horizontalPadding: CGFloat = 14

    func makeBody(configuration: Configuration) -> some View {
        FeishuSecondaryBody(configuration: configuration, height: height, fontSize: fontSize, cornerRadius: cornerRadius, horizontalPadding: horizontalPadding)
    }

    private struct FeishuSecondaryBody: View {
        let configuration: ButtonStyleConfiguration
        let height: CGFloat
        let fontSize: CGFloat
        let cornerRadius: CGFloat
        let horizontalPadding: CGFloat
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.system(size: fontSize, weight: .semibold))
                .foregroundStyle(FS.primary.opacity(isEnabled ? 1 : 0.4))
                .padding(.horizontal, horizontalPadding)
                .frame(height: height)
                .background(
                    FS.primarySoft.opacity(configuration.isPressed ? 0.65 : 1),
                    in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                )
        }
    }
}

struct FeishuDangerButtonStyle: ButtonStyle {
    var height: CGFloat = 40
    var fontSize: CGFloat = 14
    var cornerRadius: CGFloat = 10
    var horizontalPadding: CGFloat = 14

    func makeBody(configuration: Configuration) -> some View {
        FeishuDangerBody(configuration: configuration, height: height, fontSize: fontSize, cornerRadius: cornerRadius, horizontalPadding: horizontalPadding)
    }

    private struct FeishuDangerBody: View {
        let configuration: ButtonStyleConfiguration
        let height: CGFloat
        let fontSize: CGFloat
        let cornerRadius: CGFloat
        let horizontalPadding: CGFloat
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.system(size: fontSize, weight: .semibold))
                .foregroundStyle(FS.danger.opacity(isEnabled ? 1 : 0.4))
                .padding(.horizontal, horizontalPadding)
                .frame(height: height)
                .background(
                    FS.danger.opacity(configuration.isPressed ? 0.18 : 0.09),
                    in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                )
        }
    }
}

struct FeishuNeutralButtonStyle: ButtonStyle {
    var height: CGFloat = 40
    var fontSize: CGFloat = 14
    var cornerRadius: CGFloat = 10
    var horizontalPadding: CGFloat = 14

    func makeBody(configuration: Configuration) -> some View {
        FeishuNeutralBody(configuration: configuration, height: height, fontSize: fontSize, cornerRadius: cornerRadius, horizontalPadding: horizontalPadding)
    }

    private struct FeishuNeutralBody: View {
        let configuration: ButtonStyleConfiguration
        let height: CGFloat
        let fontSize: CGFloat
        let cornerRadius: CGFloat
        let horizontalPadding: CGFloat
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.system(size: fontSize, weight: .medium))
                .foregroundStyle(FS.textPrimary.opacity(isEnabled ? 1 : 0.4))
                .padding(.horizontal, horizontalPadding)
                .frame(height: height)
                .background(
                    FS.fill.opacity(configuration.isPressed ? 0.65 : 1),
                    in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(FS.border, lineWidth: 0.5)
                )
        }
    }
}

// MARK: - Shared small controls

struct FeishuSectionHeader: View {
    let title: String
    var subtitle: String? = nil
    var count: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(FS.textPrimary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(FS.textSecondary)
                }
            }
            if let count {
                Text(count)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(FS.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(FS.primarySoft, in: Capsule())
            }
            Spacer(minLength: 0)
        }
    }
}

struct FeishuEmptyState: View {
    let icon: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            FeishuIconBadge(icon: icon, color: FS.primary, size: 56)
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(FS.textPrimary)
            Text(message)
                .font(.footnote)
                .foregroundStyle(FS.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(FeishuPrimaryButtonStyle(height: 40, fontSize: 14))
                    .padding(.top, 4)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity)
        .feishuCard()
    }
}
