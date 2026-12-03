import AppKit
import ApplicationServices
import SwiftUI

struct ControlPanelView: View {
    @ObservedObject var config = TouchBarConfig.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Group {
                    if let appIcon = NSApp.applicationIconImage {
                        Image(nsImage: appIcon)
                            .resizable()
                            .scaledToFit()
                    } else {
                        Image(systemName: "rectangle.and.hand.point.up.left.filled")
                            .font(.system(size: 26))
                            .foregroundColor(.accentColor)
                            .background(Color.accentColor.opacity(0.12))
                    }
                }
                .frame(width: 44, height: 44)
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

            Toggle(isOn: $config.isFullTakeoverEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("全条接管模式 (placement = 1)")
                        .font(.body.weight(.medium))
                    Text("保留默认控制条交互（展开、亮度、音量、静音），仅将原 Siri 替换为 Muse")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .toggleStyle(.switch)
            .disabled(!config.isTouchBarEnabled)

            VStack(alignment: .leading, spacing: 10) {
                Text("功能模块")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)

                ButtonRow(
                    icon: Image(systemName: "square.grid.2x2.fill")
                        .font(.system(size: 16))
                        .foregroundColor(.accentColor),
                    title: "应用快速切换栏",
                    subtitle: "左侧显示已打开应用的纯图标列表，支持滑动切换",
                    isOn: $config.isAppSwitcherEnabled,
                    disabled: !config.isTouchBarEnabled
                )

                Divider()

                ButtonRow(
                    icon: Image(nsImage: CustomButtonAction.muse.iconImage()),
                    title: "Muse 快捷交互",
                    subtitle: "未开启时先启动，点击触发下方所选交互模式",
                    isOn: $config.isMuseEnabled,
                    disabled: !config.isTouchBarEnabled
                )

                if config.isMuseEnabled {
                    Picker("Muse 模式", selection: $config.museMode) {
                        ForEach(MuseMode.allCases, id: \.self) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .disabled(!config.isTouchBarEnabled)
                    .padding(.leading, 36)
                }

                Divider()

                ButtonRow(
                    icon: Image(systemName: "camera.viewfinder")
                        .font(.system(size: 16))
                        .foregroundColor(.accentColor),
                    title: "全屏截图",
                    subtitle: "立即对当前聚焦屏幕截图、播放快门并复制",
                    isOn: $config.isScreenshotEnabled,
                    disabled: !config.isTouchBarEnabled
                )

                Divider()

                ButtonRow(
                    icon: Image(systemName: "music.note")
                        .font(.system(size: 16))
                        .foregroundColor(.pink),
                    title: "Apple Music 歌词联动",
                    subtitle: "Apple Music 播放时显示封面、逐字高亮歌词与播控",
                    isOn: $config.isMusicLyricsEnabled,
                    disabled: !config.isTouchBarEnabled
                )

                if config.isMusicLyricsEnabled {
                    HStack(spacing: 8) {
                        Text("歌词偏移: \(String(format: "%+.1fs", config.lyricsTimeOffset))")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .monospacedDigit()

                        Spacer()

                        Button("-0.2s") {
                            config.lyricsTimeOffset = max(-3.0, ((config.lyricsTimeOffset - 0.2) * 10).rounded() / 10)
                        }
                        .controlSize(.small)

                        Button("归零") {
                            config.lyricsTimeOffset = 0.0
                        }
                        .controlSize(.small)

                        Button("+0.2s") {
                            config.lyricsTimeOffset = min(3.0, ((config.lyricsTimeOffset + 0.2) * 10).rounded() / 10)
                        }
                        .controlSize(.small)
                    }
                    .disabled(!config.isTouchBarEnabled)
                    .padding(.leading, 36)
                }

                Divider()

                ButtonRow(
                    icon: Image(systemName: "mic.fill")
                        .font(.system(size: 16))
                        .foregroundColor(.purple),
                    title: "Apple 播客联动",
                    subtitle: "播客播放时左侧显示封面、名称与博主，右侧支持后退 15s / 暂停 / 快进 30s",
                    isOn: $config.isPodcastsEnabled,
                    disabled: !config.isTouchBarEnabled
                )
            }
            .padding(12)
            .background(Color(NSColor.controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 10))

            HStack(spacing: 8) {
                Image(systemName: config.isAccessibilityTrusted ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                    .foregroundColor(config.isAccessibilityTrusted ? .green : .orange)
                Text(config.isAccessibilityTrusted ? "辅助功能权限已开启" : "Muse 模拟按键需要辅助功能权限")
                    .font(.caption)
                    .foregroundColor(.secondary)

                Spacer()

                if !config.isAccessibilityTrusted {
                    Button("刷新 / 授权") {
                        config.refreshAccessibilityStatus(prompt: true)
                    }
                    .controlSize(.small)
                }
            }
        }
        .padding(20)
        .frame(width: 400)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            config.refreshAccessibilityStatus()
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
