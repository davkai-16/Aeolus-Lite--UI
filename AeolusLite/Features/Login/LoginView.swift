import SwiftUI

/// 登录页：手机号 + 密码 / 短信验证码。
/// 登录、验证码、倒计时、协议勾选等逻辑完全保持原样，仅重做视觉层。
struct LoginView: View {

    enum Method: String, CaseIterable {
        case password = "密码登录"
        case sms = "验证码登录"
    }

    @State private var method: Method = .password
    @State private var phone = ""
    @State private var password = ""
    @State private var smsCode = ""
    @State private var agreed = true
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var smsHint: String?
    @State private var countdown = 0
    @State private var countdownTimer: Timer?

    var body: some View {
        ZStack {
            AppTheme.background.ignoresSafeArea()
            ambientGlow.ignoresSafeArea().allowsHitTesting(false)

            ScrollView {
                VStack(alignment: .leading, spacing: AppSpacing.xxl) {
                    brandHeader
                    methodPicker
                    fields

                    if let errorMessage {
                        banner(errorMessage, tint: AppTheme.danger, icon: "exclamationmark.circle.fill")
                    }
                    if let smsHint {
                        banner(smsHint, tint: AppTheme.warning, icon: "info.circle.fill")
                    }

                    loginButton
                    agreementRow
                    mockHint
                }
                .padding(.horizontal, 24)
                .padding(.top, 56)
                .padding(.bottom, AppSpacing.xxxl)
            }
        }
    }

    // MARK: - 品牌区

    private var brandHeader: some View {
        VStack(alignment: .leading, spacing: AppSpacing.lg) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(AppTheme.accentGradient)
                Image(systemName: "car.side.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 60, height: 60)
            .shadow(color: AppTheme.accent.opacity(0.32), radius: 18, x: 0, y: 8)

            VStack(alignment: .leading, spacing: 6) {
                Text("风神智控")
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(AppTheme.label)
                Text("Lite · 远程控制与蓝牙钥匙")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.labelSecondary)
            }
        }
    }

    private var methodPicker: some View {
        Picker("登录方式", selection: $method) {
            ForEach(Method.allCases, id: \.self) { m in
                Text(m.rawValue).tag(m)
            }
        }
        .pickerStyle(.segmented)
        .tint(AppTheme.accent)
    }

    // MARK: - 输入区

    @ViewBuilder
    private var fields: some View {
        VStack(spacing: AppSpacing.lg) {
            fieldRow(icon: "iphone", title: "手机号") {
                TextField("", text: $phone,
                          prompt: Text("请输入 11 位手机号").foregroundStyle(AppTheme.labelQuaternary))
                    .keyboardType(.phonePad)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .foregroundStyle(AppTheme.label)
            }

            if method == .password {
                fieldRow(icon: "lock", title: "密码") {
                    SecureField("", text: $password,
                                prompt: Text("至少 6 位密码").foregroundStyle(AppTheme.labelQuaternary))
                        .textContentType(.password)
                        .foregroundStyle(AppTheme.label)
                }
            } else {
                fieldRow(icon: "message.badge", title: "短信验证码") {
                    HStack(spacing: AppSpacing.sm) {
                        TextField("", text: $smsCode,
                                  prompt: Text("6 位验证码").foregroundStyle(AppTheme.labelQuaternary))
                            .keyboardType(.numberPad)
                            .textContentType(.oneTimeCode)
                            .foregroundStyle(AppTheme.label)
                        Button(countdown > 0 ? "\(countdown)s" : "获取验证码") {
                            requestSMS()
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(countdown > 0 ? AppTheme.labelTertiary : AppTheme.accent)
                        .disabled(countdown > 0 || phone.count != 11)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func fieldRow<Content: View>(icon: String,
                                         title: String,
                                         @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            Text(title)
                .font(.footnote.weight(.medium))
                .foregroundStyle(AppTheme.labelSecondary)
            HStack(spacing: AppSpacing.md) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(AppTheme.labelTertiary)
                    .frame(width: 20)
                content()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .background(RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous).fill(AppTheme.surface))
            .overlay(RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous).stroke(AppTheme.stroke, lineWidth: 0.5))
        }
    }

    @ViewBuilder
    private func banner(_ text: String, tint: Color, icon: String) -> some View {
        HStack(alignment: .top, spacing: AppSpacing.sm) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
            Text(text)
                .font(.footnote)
                .foregroundStyle(tint)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: AppRadius.sm, style: .continuous).fill(tint.opacity(0.10)))
    }

    // MARK: - 登录按钮与协议

    private var loginButton: some View {
        Button {
            Task { await login() }
        } label: {
            HStack(spacing: AppSpacing.sm) {
                if isLoading {
                    ProgressView()
                        .tint(.white)
                }
                Text(isLoading ? "登录中…" : "登录")
            }
        }
        .buttonStyle(PrimaryButtonStyle(tint: canSubmit ? nil : AppTheme.surfaceHighlight))
        .disabled(!canSubmit || isLoading)
    }

    private var agreementRow: some View {
        Button {
            agreed.toggle()
        } label: {
            HStack(alignment: .top, spacing: AppSpacing.md) {
                Image(systemName: agreed ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(agreed ? AppTheme.accent : AppTheme.labelTertiary)
                Text("我已阅读并同意《用户协议》与《隐私政策》，本应用仅用于控制本人名下车辆。")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.labelSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
    }

    private var mockHint: some View {
        HStack(alignment: .top, spacing: AppSpacing.md) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppTheme.accent)
            Text("模拟云端环境：任意 11 位手机号 + ≥6 位密码即可登录；验证码登录请先获取，验证码为 \(MockBackend.mockSMSCode)。")
                .font(.caption)
                .foregroundStyle(AppTheme.labelSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous).fill(AppTheme.accent.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous).stroke(AppTheme.accent.opacity(0.18), lineWidth: 0.5))
    }

    // MARK: - 氛围背景

    private var ambientGlow: some View {
        RadialGradient(
            colors: [AppTheme.accent.opacity(0.14), .clear],
            center: UnitPoint(x: 0.22, y: 0.02),
            startRadius: 20,
            endRadius: 360
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - 动作（逻辑未改动）

    private var canSubmit: Bool {
        phone.count == 11 && (method == .password ? password.count >= 6 : smsCode.count == 6)
    }

    private func requestSMS() {
        Task {
            do {
                try await APIClient.shared.sendSMSCode(phone: phone)
                smsHint = "已发送验证码：\(MockBackend.mockSMSCode)（模拟）"
                countdown = 60
                countdownTimer?.invalidate()
                countdownTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { timer in
                    Task { @MainActor in
                        countdown -= 1
                        if countdown <= 0 { timer.invalidate() }
                    }
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func login() async {
        errorMessage = nil
        isLoading = true
        defer { isLoading = false }
        do {
            let session: UserSession
            switch method {
            case .password:
                session = try await APIClient.shared.login(phone: phone, password: password)
            case .sms:
                session = try await APIClient.shared.login(phone: phone, smsCode: smsCode)
            }
            UserSessionStore.shared.login(session)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
