import SwiftUI

struct ShellView: View {
    @EnvironmentObject var store: AdminStore

    var body: some View {
        HStack(spacing: 0) {
            SidebarView()
            Rectangle()
                .fill(FS.border)
                .frame(width: 0.5)
            VStack(spacing: 0) {
                TopBarView()
                Rectangle()
                    .fill(FS.border)
                    .frame(height: 0.5)
                pageBody
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .background(FS.bg)
        }
        .background(FS.bg)
    }

    @ViewBuilder
    private var pageBody: some View {
        switch store.page {
        case .overview:
            OverviewView()
        case .approvals:
            ApprovalsView()
        case .users:
            UsersView()
        case .classes:
            ClassesView()
        case .data:
            DataCenterView()
        case .quota:
            QuotaView()
        case .llm:
            LLMConfigView()
        case .server:
            ServerConfigView()
        }
    }
}

private struct SidebarView: View {
    @EnvironmentObject var store: AdminStore

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(LinearGradient(colors: [FS.primary, Color(hex: 0x5B8CFF)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 36, height: 36)
                    Text("杏")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("杏坛点睛")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(FS.text)
                    Text("后台管理")
                        .font(.system(size: 11))
                        .foregroundStyle(FS.text3)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 16)

            VStack(spacing: 4) {
                ForEach(AdminPage.allCases.filter { $0.group == 0 }) { page in
                    SidebarButton(page: page, badge: page == .approvals && store.pendingCount > 0 ? store.pendingCount : nil)
                }
                Rectangle()
                    .fill(FS.border)
                    .frame(height: 0.5)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 8)
                ForEach(AdminPage.allCases.filter { $0.group == 1 }) { page in
                    SidebarButton(page: page, badge: nil)
                }
            }
            .padding(.horizontal, 12)

            Spacer()

            Rectangle()
                .fill(FS.border)
                .frame(height: 0.5)
                .padding(.horizontal, 14)

            VStack(spacing: 10) {
                HStack(spacing: 9) {
                    ZStack {
                        Circle()
                            .fill(FS.primarySoft)
                            .frame(width: 34, height: 34)
                        Text(String((store.me?.name ?? "管").prefix(1)))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(FS.primary)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(store.me?.name ?? "管理员")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(FS.text)
                            .lineLimit(1)
                        Text(store.me?.login ?? "admin")
                            .font(.system(size: 11))
                            .foregroundStyle(FS.text3)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                FSButton(title: "退出登录", systemImage: "rectangle.portrait.and.arrow.right", kind: .ghost, fullWidth: true) {
                    store.logout()
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
        }
        .frame(width: 216)
        .background(FS.card)
    }
}

private struct SidebarButton: View {
    @EnvironmentObject var store: AdminStore
    let page: AdminPage
    let badge: Int?
    @State private var hovering = false

    private var selected: Bool { store.page == page }

    var body: some View {
        Button {
            store.page = page
        } label: {
            HStack(spacing: 9) {
                Image(systemName: page.icon)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .frame(width: 18)
                Text(page.title)
                    .font(.system(size: 13, weight: selected ? .semibold : .medium))
                Spacer(minLength: 0)
                if let badge {
                    Text("\(badge)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .frame(minWidth: 18, minHeight: 18)
                        .background(FS.danger, in: Capsule())
                }
            }
            .foregroundStyle(selected ? FS.primary : FS.text2)
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? FS.primarySoft : (hovering ? FS.fill : Color.clear))
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct TopBarView: View {
    @EnvironmentObject var store: AdminStore

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(store.page.title)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(FS.text)
                Text(store.page.subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(FS.text2)
            }
            Spacer()
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(FS.success)
                        .frame(width: 6, height: 6)
                    Text("服务运行中")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(FS.success)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(FS.successSoft, in: Capsule())

                FSButton(title: "刷新", systemImage: "arrow.clockwise", kind: .ghost, small: true) {
                    store.reloadTick += 1
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }
}
