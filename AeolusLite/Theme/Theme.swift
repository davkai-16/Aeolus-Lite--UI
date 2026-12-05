import SwiftUI
import Foundation

// MARK: - 十六进制颜色（设计系统统一入口）

extension Color {
    init(hex: String) {
        let raw = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: raw).scanHexInt64(&value)
        let a, r, g, b: UInt64
        switch raw.count {
        case 3:
            (a, r, g, b) = (255, (value >> 8) * 17, (value >> 4 & 0xF) * 17, (value & 0xF) * 17)
        case 6:
            (a, r, g, b) = (255, value >> 16, value >> 8 & 0xFF, value & 0xFF)
        case 8:
            (a, r, g, b) = (value >> 24, value >> 16 & 0xFF, value >> 8 & 0xFF, value & 0xFF)
        default:
            (a, r, g, b) = (255, 0, 0, 0)
        }
        self.init(.sRGB,
                  red: Double(r) / 255,
                  green: Double(g) / 255,
                  blue: Double(b) / 255,
                  opacity: Double(a) / 255)
    }
}

// MARK: - 设计系统：语义化颜色 / 间距 / 圆角 / 动效

/// 深色主题的语义化色板。层级由背景 → 卡片 → 抬升卡片 → 高亮递进，
/// 文字按 primary / secondary / tertiary / quaternary 四级衰减，避免纯黑扁平化。
enum AppTheme {

    // 背景与表面（由深到浅 = 由远到近）
    static let background      = Color(hex: "0B0D12")
    static let surface         = Color(hex: "151821")
    static let surfaceElevated = Color(hex: "1D212C")
    static let surfaceHighlight = Color(hex: "272C39")

    // 描边与分隔（半透明，随底层自然融合）
    static let separator = Color.white.opacity(0.07)
    static let stroke    = Color.white.opacity(0.10)

    // 文字四级
    static let label            = Color.white
    static let labelSecondary   = Color(hex: "A2A7B4")
    static let labelTertiary    = Color(hex: "727888")
    static let labelQuaternary  = Color(hex: "4E5462")

    // 品牌与语义状态色
    static let accent   = Color(hex: "4CC2E8")
    static let success  = Color(hex: "34C759")
    static let warning  = Color(hex: "FF9F0A")
    static let danger   = Color(hex: "FF453A")

    // 品牌渐变（按钮 / 高亮区域）
    static let accentGradient = LinearGradient(
        colors: [Color(hex: "62D4F2"), Color(hex: "2E9BD4")],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    /// 大面积空态渐变（表面抬升用的冷色渐变）
    static let elevatedGradient = LinearGradient(
        colors: [surfaceElevated, surface],
        startPoint: .top,
        endPoint: .bottom
    )
}

/// 间距刻度（8pt 栅格）
enum AppSpacing {
    static let xs: CGFloat   = 4
    static let sm: CGFloat   = 8
    static let md: CGFloat   = 12
    static let lg: CGFloat   = 16
    static let xl: CGFloat   = 20
    static let xxl: CGFloat  = 24
    static let xxxl: CGFloat = 32
}

/// 圆角刻度：连续圆角（continuous）让曲线更自然
enum AppRadius {
    static let sm: CGFloat   = 10
    static let md: CGFloat   = 14
    static let lg: CGFloat   = 18
    static let xl: CGFloat   = 24
}

// MARK: - 通用视图修饰符

extension View {

    /// 标准卡片容器：连续圆角 + 1px 描边 + 柔和投影。
    /// 只给内容层加描边和阴影，毛玻璃仅留给导航/工具栏等控件层。
    func appCard(cornerRadius: CGFloat = AppRadius.lg,
                 fill: Color = AppTheme.surface,
                 border: Color = AppTheme.stroke) -> some View {
        self
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(fill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(border, lineWidth: 0.5)
            )
            .shadow(color: Color.black.opacity(0.28), radius: 14, x: 0, y: 6)
    }

    /// 细描边（用于卡片内分组）
    func hairline(_ color: Color = AppTheme.stroke, cornerRadius: CGFloat = AppRadius.md) -> some View {
        self.overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(color, lineWidth: 0.5)
        )
    }
}

// MARK: - 按钮样式（弹簧反馈 · 可打断 · 从实时值起播）

/// 主操作按钮：品牌渐变、按下缩放 + 降透明，弹簧默认临界阻尼
struct PrimaryButtonStyle: ButtonStyle {
    var tint: Color?

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(
                RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous)
                    .fill(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(AppTheme.accentGradient))
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous)
                    .stroke(Color.white.opacity(0.16), lineWidth: 0.5)
            )
            .opacity(configuration.isPressed ? 0.88 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.spring(response: 0.30, dampingFraction: 0.75), value: configuration.isPressed)
    }
}

/// 通用按压缩放（默认阻尼弹簧，无弹跳）
struct PressScaleStyle: ButtonStyle {
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.70), value: configuration.isPressed)
    }
}

/// 导航栏圆形图标按钮（44pt 点击目标）
struct IconCircleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: 44, height: 44)
            .background(Circle().fill(AppTheme.surface.opacity(0.92)))
            .overlay(Circle().stroke(AppTheme.stroke, lineWidth: 0.5))
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.70), value: configuration.isPressed)
    }
}

/// 胶囊次级按钮（保留旧引用兼容）
struct PillButtonStyle: ButtonStyle {
    var tint: Color = AppTheme.accent

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .background(Capsule().fill(tint))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.30, dampingFraction: 0.75), value: configuration.isPressed)
    }
}

/// 控制卡片按钮（保留旧引用兼容）
struct ControlButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous)
                    .fill(configuration.isPressed ? AppTheme.surfaceHighlight : AppTheme.surface)
            )
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.70), value: configuration.isPressed)
    }
}

// MARK: - 通用小组件

/// 状态徽章：圆点 + 文字，颜色即语义（不单靠颜色，另有文字 label）
struct StatusBadge: View {
    let text: String
    var tint: Color = AppTheme.success

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(tint).frame(width: 6, height: 6)
            Text(text)
                .font(.footnote.weight(.medium))
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(tint.opacity(0.12)))
    }
}

/// 区块标题：左侧标题 + 右侧辅助说明
struct SectionHeader: View {
    let title: String
    var trailing: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.headline)
                .foregroundStyle(AppTheme.label)
            Spacer(minLength: AppSpacing.sm)
            if let trailing = trailing {
                Text(trailing)
                    .font(.footnote)
                    .foregroundStyle(AppTheme.labelTertiary)
                    .lineLimit(1)
            }
        }
    }
}

// MARK: - 旧色板兼容别名（避免遗漏引用导致编译失败）

enum Theme {
    static let background      = AppTheme.background
    static let card            = AppTheme.surface
    static let cardHighlight   = AppTheme.surfaceHighlight
    static let textPrimary     = AppTheme.label
    static let textSecondary   = AppTheme.labelSecondary
    static let accent          = AppTheme.accent
    static let success         = AppTheme.success
    static let warning         = AppTheme.warning
    static let danger          = AppTheme.danger
}
