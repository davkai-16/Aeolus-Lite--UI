import SwiftUI

/// 车辆控制台主页。
/// 布局：顶部导航 → 车况概览 → 3D 车模舞台 → 快捷控制 → 更多控制 → 通道状态。
/// 所有指令执行、确认、轮询、3D 手势与数据逻辑均保持原样，仅重做视觉层。
struct HomeView: View {

    @ObservedObject private var store = UserSessionStore.shared
    @StateObject private var ble = BLEKeyManager.shared
    @StateObject private var car3d = Car3DController()

    @State private var busyCommand: RemoteCommand?
    @State private var toast: String?
    @State private var confirmCommand: RemoteCommand?
    @State private var showBluetoothSheet = false
    @State private var showSettings = false
    @State private var statusTimer: Timer?
    @State private var lastDrag: CGSize = .zero
    @State private var pinchStarted = false

    var body: some View {
        ZStack(alignment: .top) {
            // 底层背景 + 顶部冷色辉光（只做氛围，不拦截交互）
            AppTheme.background.ignoresSafeArea()
            ambientGlow.ignoresSafeArea().allowsHitTesting(false)

            ScrollView {
                VStack(spacing: AppSpacing.xl) {
                    header
                    overviewCard
                    carStageCard
                    commandsSection
                    channelFooter
                }
                .padding(.horizontal, AppSpacing.xl)
                .padding(.top, AppSpacing.sm)
                .padding(.bottom, AppSpacing.xxxl)
            }
            .refreshable {
                await store.refreshStatus()
            }

            if let command = busyCommand {
                commandHUD(command)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if let toast {
                toastView(toast)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
        }
        .onAppear(perform: startAutoRefresh)
        .onDisappear { statusTimer?.invalidate() }
        .sheet(isPresented: $showBluetoothSheet) { BluetoothKeyView() }
        .sheet(isPresented: $showSettings) { SettingsSheet() }
        .alert(item: $confirmCommand) { command in
            Alert(
                title: Text("确认执行「\(command.title)」？"),
                message: Text("将通过\(ble.state.isLinked ? "蓝牙通道" : "云端通道")向车辆下发指令。"),
                primaryButton: .default(Text("执行")) { run(command) },
                secondaryButton: .cancel()
            )
        }
    }

    // MARK: - 顶部导航

    /// 车型标题简化显示（完整车型仍在设置页），避免长文本挤压图标按钮
    private var shortModel: String {
        let model = store.vehicle?.model ?? "正在获取车辆…"
        let parts = model.split(separator: " ")
        return parts.count >= 2 ? "\(parts[0]) \(parts[1])" : model
    }

    private var header: some View {
        HStack(spacing: AppSpacing.md) {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(AppTheme.accentGradient)
                Image(systemName: "car.side.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 44, height: 44)
            .shadow(color: AppTheme.accent.opacity(0.28), radius: 10, x: 0, y: 4)

            VStack(alignment: .leading, spacing: 3) {
                Text(shortModel)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(AppTheme.label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(store.vehicle?.plateNo ?? "—")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.labelSecondary)
            }

            Spacer(minLength: AppSpacing.sm)

            Button {
                showBluetoothSheet = true
            } label: {
                Image(systemName: ble.state.isLinked ? "dot.radiowaves.left.and.right" : "dot.radiowaves.up.forward")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(ble.state.isLinked ? AppTheme.success : AppTheme.labelSecondary)
            }
            .buttonStyle(IconCircleButtonStyle())
            .accessibilityLabel("蓝牙钥匙")

            Button {
                showSettings = true
            } label: {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(AppTheme.labelSecondary)
            }
            .buttonStyle(IconCircleButtonStyle())
            .accessibilityLabel("设置")
        }
        .padding(.vertical, AppSpacing.sm)
    }

    // MARK: - 车况概览卡

    private var overviewCard: some View {
        VStack(alignment: .leading, spacing: AppSpacing.lg) {
            SectionHeader(title: "车辆状态", trailing: "实时")

            HStack(spacing: AppSpacing.sm) {
                StatusBadge(text: store.status.isLocked ? "已上锁" : "已解锁",
                            tint: store.status.isLocked ? AppTheme.success : AppTheme.warning)
                StatusBadge(text: store.status.isParked ? "已驻车" : "行驶中",
                            tint: store.status.isParked ? AppTheme.success : AppTheme.warning)
                if store.status.engineRunning {
                    StatusBadge(text: "发动机运行中", tint: AppTheme.accent)
                }
                if store.status.acOn {
                    StatusBadge(text: "空调开启", tint: AppTheme.accent)
                }
                Spacer(minLength: 0)
            }

            Divider().background(AppTheme.separator)

            HStack(alignment: .top, spacing: 0) {
                metric(title: "剩余油量",
                       value: "\(store.status.fuelPercent)%",
                       progress: store.status.fuelPercent,
                       tint: AppTheme.accent)
                Spacer(minLength: AppSpacing.sm)
                metric(title: "小电瓶",
                       value: "\(store.status.batteryPercent)%",
                       progress: store.status.batteryPercent,
                       tint: AppTheme.success)
                Spacer(minLength: AppSpacing.sm)
                VStack(alignment: .leading, spacing: 8) {
                    Text("总里程")
                        .font(.footnote)
                        .foregroundStyle(AppTheme.labelSecondary)
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text("\(Int(store.status.odometerKM))")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(AppTheme.label)
                            .monospacedDigit()
                        Text("km")
                            .font(.caption)
                            .foregroundStyle(AppTheme.labelTertiary)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                }
                .frame(width: 92, alignment: .leading)
            }
        }
        .padding(AppSpacing.lg + 2)
        .appCard()
    }

    private func metric(title: String, value: String, progress: Int, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(AppTheme.labelSecondary)
            Text(value)
                .font(.title3.weight(.semibold))
                .foregroundStyle(AppTheme.label)
                .monospacedDigit()
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(AppTheme.surfaceHighlight)
                    Capsule()
                        .fill(tint)
                        .frame(width: max(5, geo.size.width * CGFloat(min(100, max(0, progress))) / 100))
                }
            }
            .frame(height: 5)
        }
        .frame(width: 92, alignment: .leading)
    }

    // MARK: - 3D 车模舞台卡

    private var carStageCard: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("车辆预览")
                    .font(.headline)
                    .foregroundStyle(AppTheme.label)
                Spacer(minLength: AppSpacing.sm)
                Label("拖动旋转 · 双指缩放", systemImage: "hand.draw")
                    .font(.caption)
                    .foregroundStyle(AppTheme.labelTertiary)
            }
            .padding(.horizontal, AppSpacing.lg + 2)
            .padding(.top, AppSpacing.lg + 2)

            carStage

            angleSnapRow
                .padding(.horizontal, AppSpacing.lg + 2)
                .padding(.bottom, AppSpacing.lg + 2)
        }
        .appCard()
    }

    private var carStage: some View {
        ZStack {
            // 地台光晕
            Ellipse()
                .fill(
                    RadialGradient(colors: [AppTheme.accent.opacity(0.16), .clear],
                                   center: .center, startRadius: 10, endRadius: 160)
                )
                .frame(width: 330, height: 130)
                .offset(y: 112)

            Car3DView(controller: car3d)
                .frame(height: 300)

            // 四角胎压
            TireBadge(position: .frontLeft,
                      pressure: store.status.tirePressures[0],
                      temp: store.status.tireTemps[0])
                .offset(x: -148, y: -124)
            TireBadge(position: .frontRight,
                      pressure: store.status.tirePressures[1],
                      temp: store.status.tireTemps[1])
                .offset(x: 148, y: -124)
            TireBadge(position: .rearLeft,
                      pressure: store.status.tirePressures[2],
                      temp: store.status.tireTemps[2])
                .offset(x: -148, y: 112)
            TireBadge(position: .rearRight,
                      pressure: store.status.tirePressures[3],
                      temp: store.status.tireTemps[3])
                .offset(x: 148, y: 112)
        }
        .frame(height: 300)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { g in
                    let dx = g.translation.width - lastDrag.width
                    let dy = g.translation.height - lastDrag.height
                    lastDrag = g.translation
                    car3d.orbit(dx: dx, dy: dy)
                }
                .onEnded { _ in
                    lastDrag = .zero
                    car3d.endOrbit()
                }
        )
        .simultaneousGesture(
            MagnificationGesture()
                .onChanged { s in
                    if !pinchStarted {
                        car3d.zoomBegin()
                        pinchStarted = true
                    }
                    car3d.zoom(scale: s)
                }
                .onEnded { _ in
                    car3d.zoomEnd()
                    pinchStarted = false
                }
        )
    }

    /// 视角快捷吸附：正面 / 侧面 / 尾部 / 俯视
    private var angleSnapRow: some View {
        HStack(spacing: AppSpacing.sm) {
            angleChip("侧面") { car3d.snap(yaw: 0, pitch: 0.30) }
            angleChip("正面") { car3d.snap(yaw: .pi / 2, pitch: 0.30) }
            angleChip("尾部") { car3d.snap(yaw: -.pi / 2, pitch: 0.30) }
            angleChip("俯视") { car3d.snap(yaw: nil, pitch: 1.42) }
            Spacer(minLength: 0)
        }
        .padding(.top, AppSpacing.sm)
    }

    private func angleChip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(.medium))
                .foregroundStyle(AppTheme.labelSecondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Capsule().fill(AppTheme.surfaceElevated))
                .overlay(Capsule().stroke(AppTheme.stroke, lineWidth: 0.5))
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .accessibilityLabel("视角：\(title)")
    }

    // MARK: - 控制区

    private var commandsSection: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            SectionHeader(title: "快捷控制", trailing: "点击即下发")
            primaryCommands

            SectionHeader(title: "更多控制")
                .padding(.top, AppSpacing.sm)
            secondaryChips
        }
    }

    private var primaryCommands: some View {
        let items: [(command: RemoteCommand, active: Bool)] = [
            (store.status.isLocked ? .unlock : .lock, false),
            (.climate, store.status.acOn),
            (.findCar, false),
            (.openTrunk, false),
            (.engineStart, store.status.engineRunning)
        ]
        return HStack(alignment: .top, spacing: AppSpacing.sm) {
            ForEach(items.indices, id: \.self) { index in
                let item = items[index]
                CommandCircle(command: item.command, active: item.active) {
                    if item.command.requiresConfirm {
                        confirmCommand = item.command
                    } else {
                        run(item.command)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var secondaryChips: some View {
        let chips: [RemoteCommand] = [.closeWindows, .ventWindows, .openSunroof, .tiltSunroof]
        return LazyVGrid(
            columns: [GridItem(.flexible(), spacing: AppSpacing.sm),
                      GridItem(.flexible(), spacing: AppSpacing.sm)],
            spacing: AppSpacing.sm
        ) {
            ForEach(chips) { chip in
                CommandChip(command: chip) {
                    run(chip)
                }
            }
        }
    }

    private var channelFooter: some View {
        HStack(spacing: AppSpacing.md) {
            ZStack {
                Circle()
                    .fill((ble.state.isLinked ? AppTheme.success : AppTheme.warning).opacity(0.15))
                    .frame(width: 26, height: 26)
                Circle()
                    .fill(ble.state.isLinked ? AppTheme.success : AppTheme.warning)
                    .frame(width: 7, height: 7)
            }
            Text(ble.state.isLinked
                 ? "蓝牙钥匙已连接 · 近场指令走蓝牙"
                 : "蓝牙未连接 · 指令将通过云端下发")
                .font(.footnote)
                .foregroundStyle(AppTheme.labelSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous).fill(AppTheme.surface.opacity(0.6)))
        .hairline()
    }

    // MARK: - HUD / Toast（控件层用材质）

    private func commandHUD(_ command: RemoteCommand) -> some View {
        VStack(spacing: 14) {
            ProgressView()
                .tint(AppTheme.accent)
                .scaleEffect(1.15)
            Text("正在执行「\(command.title)」…")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(AppTheme.label)
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 22)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous)
                .stroke(AppTheme.stroke, lineWidth: 0.5)
        )
        .shadow(color: Color.black.opacity(0.4), radius: 24, x: 0, y: 10)
    }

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

    // MARK: - 氛围背景

    private var ambientGlow: some View {
        VStack(spacing: 0) {
            LinearGradient(
                colors: [AppTheme.accent.opacity(0.12), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 300)
            Spacer(minLength: 0)
        }
    }

    // MARK: - 指令执行（逻辑未改动）

    private func run(_ command: RemoteCommand) {
        Task {
            busyCommand = command
            do {
                // 蓝牙已连接且指令支持蓝牙通道 → 走蓝牙；否则走云端
                let message: String
                if ble.state.isLinked {
                    message = try await ble.send(command: command)
                } else {
                    message = try await APIClient.shared.sendCommand(command, vehicleID: store.vehicle?.id ?? "")
                }
                await store.refreshStatus()
                showToast(message)
            } catch {
                showToast(error.localizedDescription)
            }
            busyCommand = nil
        }
    }

    private func showToast(_ message: String) {
        withAnimation { toast = message }
        Task {
            try? await Task.sleep(for: .seconds(2.4))
            withAnimation { toast = nil }
        }
    }

    // MARK: - 自动刷新（30 秒轮询车况，逻辑未改动）

    private func startAutoRefresh() {
        Task { await store.refreshStatus() }
        statusTimer?.invalidate()
        statusTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            Task { @MainActor in
                await store.refreshStatus()
            }
        }
    }
}

// MARK: - 主控按钮（圆角卡片，图标 + 文字）

struct CommandCircle: View {
    let command: RemoteCommand
    var active: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: AppSpacing.sm) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(active
                              ? AnyShapeStyle(AppTheme.accentGradient)
                              : AnyShapeStyle(AppTheme.elevatedGradient))
                    Image(systemName: command.icon)
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(active ? Color.white : AppTheme.label)
                }
                .frame(width: 46, height: 46)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(active ? AppTheme.accent.opacity(0.55) : AppTheme.stroke, lineWidth: 0.5)
                )
                .shadow(color: active ? AppTheme.accent.opacity(0.28) : .clear, radius: 10, x: 0, y: 4)

                Text(command.title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(active ? AppTheme.accent : AppTheme.labelSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous)
                    .fill(active ? AppTheme.accent.opacity(0.10) : AppTheme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous)
                    .stroke(active ? AppTheme.accent.opacity(0.32) : AppTheme.stroke, lineWidth: 0.5)
            )
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .accessibilityLabel(command.title)
    }
}

// MARK: - 次级控制按钮（横向小卡片）

struct CommandChip: View {
    let command: RemoteCommand
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: AppSpacing.sm) {
                Image(systemName: command.icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(AppTheme.accent)
                    .frame(width: 22)
                Text(command.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppTheme.label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous).fill(AppTheme.surface))
            .overlay(RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous).stroke(AppTheme.stroke, lineWidth: 0.5))
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .accessibilityLabel(command.title)
    }
}

// MARK: - 油量表条（保留旧引用兼容）

struct GaugeBar: View {
    let percent: Int
    var tint: Color = AppTheme.accent

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(AppTheme.surfaceHighlight)
                Capsule()
                    .fill(tint)
                    .frame(width: geo.size.width * CGFloat(min(100, max(0, percent))) / 100)
            }
        }
        .frame(height: 5)
    }
}

// MARK: - 胎压角标

enum TirePosition {
    case frontLeft, frontRight, rearLeft, rearRight
}

struct TireBadge: View {
    let position: TirePosition
    let pressure: Double
    let temp: Int

    private var isLow: Bool { pressure < 2.0 }

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 3) {
                Text(String(format: "%.2f", pressure))
                    .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(isLow ? AppTheme.warning : AppTheme.label)
                Text("bar")
                    .font(.system(size: 8, weight: .medium))
                    .foregroundStyle(AppTheme.labelTertiary)
            }
            Text("\(temp)°")
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .foregroundStyle(AppTheme.labelTertiary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Capsule().fill(AppTheme.surface.opacity(0.85)))
        .overlay(
            Capsule().stroke(isLow ? AppTheme.warning.opacity(0.55) : AppTheme.stroke, lineWidth: 0.5)
        )
    }
}

// MARK: - 设置面板

struct SettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = UserSessionStore.shared
    @ObservedObject private var ble = BLEKeyManager.shared

    var body: some View {
        NavigationStack {
            ZStack {
                AppTheme.background.ignoresSafeArea()

                List {
                    Section("账户") {
                        infoRow(title: "手机号", value: store.phone)
                        infoRow(title: "车辆 VIN", value: store.vehicle?.vin ?? "—")
                    }
                    Section("车辆信息") {
                        infoRow(title: "车型", value: store.vehicle?.model ?? "—")
                        infoRow(title: "总里程", value: "\(Int(store.status.odometerKM)) km")
                        infoRow(title: "小电瓶", value: "\(store.status.batteryPercent)%")
                    }
                    Section("连接与调试") {
                        Toggle("蓝牙钥匙使用模拟协议", isOn: $ble.useSimulator)
                        Toggle("云端接口使用 Mock 模拟", isOn: Binding(
                            get: { APIClient.shared.useMock },
                            set: { APIClient.shared.useMock = $0 }
                        ))
                    }
                    Section {
                        Button("退出登录", role: .destructive) {
                            store.logout()
                            dismiss()
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .listRowSeparatorTint(AppTheme.separator)
                .tint(AppTheme.accent)
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(AppTheme.accent)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private func infoRow(title: String, value: String) -> some View {
        HStack(alignment: .top, spacing: AppSpacing.md) {
            Text(title)
                .font(.body)
                .foregroundStyle(AppTheme.labelSecondary)
            Spacer(minLength: AppSpacing.sm)
            Text(value)
                .font(.body)
                .foregroundStyle(AppTheme.label)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
        }
    }
}
