import AppKit
import ApplicationServices
import SwiftUI

struct ControlPanelView: View {
    @ObservedObject var config = TouchBarConfig.shared
    @State private var isAccessibilityTrusted = AXIsProcessTrusted()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "rectangle.and.hand.point.up.left.filled")
                    .font(.system(size: 26))
                    .foregroundColor(.accentColor)
                    .frame(width: 40, height: 40)
                    .background(Color.accentColor.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                VStack(alignment: .leading, spacing: 2) {
                    Text("Magic-TorchBar")
                        .font(.headline)
                    Text("管理 Touch Bar 常驻快捷按钮")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }

                Spacer()
            }

            Divider()

            Toggle(isOn: $config.isTouchBarEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("启用自定义 Touch Bar")
                        .font(.body.weight(.medium))
                    Text("关闭后将恢复系统原版 Touch Bar")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .toggleStyle(.switch)

            VStack(alignment: .leading, spacing: 10) {
                Text("功能按钮")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)

                ButtonRow(
                    icon: Image(nsImage: CustomButtonAction.muse.iconImage()),
                    title: "Muse 快捷交互",
                    subtitle: "未开启时先启动，再模拟双击右 Option",
                    isOn: $config.isMuseEnabled,
                    disabled: !config.isTouchBarEnabled
                )

                ButtonRow(
                    icon: Image(systemName: "camera.viewfinder")
                        .font(.system(size: 16))
                        .foregroundColor(.accentColor),
                    title: "全屏截图",
                    subtitle: "立即对当前聚焦屏幕截图、播放快门并复制",
                    isOn: $config.isScreenshotEnabled,
                    disabled: !config.isTouchBarEnabled
                )
            }
            .padding(12)
            .background(Color(NSColor.controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 10))

            HStack(spacing: 8) {
                Image(systemName: isAccessibilityTrusted ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                    .foregroundColor(isAccessibilityTrusted ? .green : .orange)
                Text(isAccessibilityTrusted ? "辅助功能权限已开启" : "Muse 模拟按键需要辅助功能权限")
                    .font(.caption)
                    .foregroundColor(.secondary)

                Spacer()

                if !isAccessibilityTrusted {
                    Button("刷新 / 授权") {
                        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                        isAccessibilityTrusted = AXIsProcessTrustedWithOptions(options)
                    }
                    .controlSize(.small)
                }
            }
        }
        .padding(20)
        .frame(width: 400)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            isAccessibilityTrusted = AXIsProcessTrusted()
        }
    }
}

private struct ButtonRow<Icon: View>: View {
    let icon: Icon
    let title: String
    let subtitle: String
    @Binding var isOn: Bool
    let disabled: Bool

    var body: some View {
        HStack(spacing: 12) {
            icon
                .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                Text(subtitle)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer()

            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .disabled(disabled)
        }
    }
}
