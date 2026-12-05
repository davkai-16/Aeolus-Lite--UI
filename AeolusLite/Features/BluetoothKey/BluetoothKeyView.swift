import SwiftUI

/// 蓝牙钥匙页：连接状态、钥匙认证、近场控车。
/// 连接 / 认证 / 控车 / 断开等逻辑完全保持原样，仅重做视觉层。
struct BluetoothKeyView: View {

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var ble = BLEKeyManager.shared
    @ObservedObject private var store = UserSessionStore.shared

    @State private var busy = false
    @State private var toast: String?

    var body: some View {
        NavigationStack {
            ZStack {
                AppTheme.background.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: AppSpacing.xxl) {
                        keyVisual
                        statusCard
                        actions
                        protocolNote
                    }
                    .padding(AppSpacing.xl)
                }

                if let toast {
                    toastView(toast)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                }
            }
            .navigationTitle("蓝牙钥匙")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(AppTheme.accent)
                }
            }
        }
    }

    // MARK: - 钥匙视觉

    private var keyVisual: some View {
        VStack(spacing: AppSpacing.lg) {
            ZStack {
                // 双重光环：连接态更亮，表达近场通道就绪
                Circle()
                    .stroke(AppTheme.accent.opacity(ble.state.isLinked ? 0.30 : 0.10), lineWidth: 1)
                    .frame(width: 244, height: 244)
                Circle()
                    .stroke(AppTheme.accent.opacity(ble.state.isLinked ? 0.16 : 0.06), lineWidth: 1)
                    .frame(width: 200, height: 200)

                ZStack {
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .fill(ble.state.isLinked
                              ? AnyShapeStyle(AppTheme.accentGradient)
                              : AnyShapeStyle(AppTheme.elevatedGradient))
                    Image(systemName: "key.fill")
                        .font(.system(size: 44, weight: .medium))
                        .foregroundStyle(ble.state.isLinked ? Color.white : AppTheme.labelTertiary)
                        .rotationEffect(.degrees(-35))
                }
                .frame(width: 128, height: 128)
                .overlay(
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .stroke(ble.state.isLinked ? AppTheme.accent.opacity(0.55) : AppTheme.stroke, lineWidth: 0.5)
                )
                .shadow(color: ble.state.isLinked
                        ? AppTheme.accent.opacity(0.30)
                        : Color.black.opacity(0.35),
                        radius: 20, x: 0, y: 8)
            }
            .frame(height: 260)

            VStack(spacing: 6) {
                Text(store.vehicle?.model ?? "—")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(AppTheme.label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(ble.state.label)
                    .font(.subheadline)
                    .foregroundStyle(ble.state.isLinked ? AppTheme.success : AppTheme.labelSecondary)
            }
        }
        .padding(.top, AppSpacing.sm)
    }

    // MARK: - 状态卡

    private var statusCard: some View {
        HStack(alignment: .top, spacing: AppSpacing.md) {
            ZStack {
                Circle()
                    .fill((ble.state.isLinked ? AppTheme.success : AppTheme.warning).opacity(0.15))
                    .frame(width: 36, height: 36)
                Image(systemName: ble.state.isLinked ? "antenna.radiowaves.left.and.right" : "exclamationmark.circle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(ble.state.isLinked ? AppTheme.success : AppTheme.warning)
            }

            VStack(alignment: .leading, spacing: 5) {
                Text(ble.state.isLinked ? "近场通道就绪" : "近场通道未建立")
                    .font(.headline)
                    .foregroundStyle(AppTheme.label)
                Text(ble.state.isLinked
                     ? "解锁/闭锁/启动等指令将直接通过蓝牙发给车辆，无需流量。"
                     : "连接后近场控车更稳定、响应更快，离开车辆范围自动断开。")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.labelSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(AppSpacing.lg)
        .appCard()
    }

    // MARK: - 操作区

    private var actions: some View {
        VStack(spacing: AppSpacing.lg) {
            if ble.state.isLinked {
                HStack(spacing: AppSpacing.md) {
                    actionButton("解锁", icon: "lock.open.fill") { sendBLE(.unlock) }
                    actionButton("上锁", icon: "lock.fill") { sendBLE(.lock) }
                    actionButton("启动", icon: "power") { sendBLE(.engineStart) }
                }

                Button("断开蓝牙钥匙") {
                    ble.disconnect()
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(AppTheme.labelSecondary)
                .padding(.top, AppSpacing.xs)
            } else {
                Button {
                    ble.connect(vehicleID: store.vehicle?.id ?? "")
                } label: {
                    HStack(spacing: AppSpacing.sm) {
                        if busy { ProgressView().tint(.white) }
                        Text(busy ? "连接中…" : "连接蓝牙钥匙")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(busy)
            }
        }
    }

    private func actionButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: AppSpacing.sm) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
                Text(title)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(AppTheme.label)
            }
            .frame(maxWidth: .infinity, minHeight: 76)
            .background(RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous).fill(AppTheme.surface))
            .overlay(RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous).stroke(AppTheme.stroke, lineWidth: 0.5))
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .disabled(busy)
    }

    // MARK: - 协议占位说明

    private var protocolNote: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            Label("协议对接说明", systemImage: "doc.text.magnifyingglass")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(AppTheme.label)
            Text("当前使用模拟协议跑通「扫描 → 连接 → 钥匙认证 → 控车」全流程。奕炫 TBox 私有 BLE 协议的服务/特征 UUID、指令码表与认证算法，需通过反编译官方 App 或 nRF Connect 实测获取后，替换 BLEProtocol.swift 中的占位值。")
                .font(.caption)
                .foregroundStyle(AppTheme.labelSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(AppSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous).fill(AppTheme.surface.opacity(0.55)))
        .overlay(RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous).stroke(AppTheme.stroke, lineWidth: 0.5))
    }

    // MARK: - Toast（控件层材质）

    private func toastView(_ message: String) -> some View {
        HStack(spacing: AppSpacing.sm) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(AppTheme.success)
            Text(message)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(AppTheme.label)
                .lineLimit(2)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(AppTheme.stroke, lineWidth: 0.5))
        .shadow(color: Color.black.opacity(0.35), radius: 16, x: 0, y: 6)
        .padding(.horizontal, AppSpacing.xl)
        .padding(.bottom, 36)
    }

    // MARK: - 动作（逻辑未改动）

    private func sendBLE(_ command: RemoteCommand) {
        busy = true
        Task {
            do {
                let msg = try await ble.send(command: command)
                await store.refreshStatus()
                showToast(msg)
            } catch {
                showToast(error.localizedDescription)
            }
            busy = false
        }
    }

    private func showToast(_ message: String) {
        withAnimation { toast = message }
        Task {
            try? await Task.sleep(for: .seconds(2.2))
            withAnimation { toast = nil }
        }
    }
}
