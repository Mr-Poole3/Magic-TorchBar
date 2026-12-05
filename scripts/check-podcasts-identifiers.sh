#!/bin/bash
# 播客 AX 识别的回归检查。
#
# Apple 改 identifier 不会报错，只会让 Touch Bar 静默地什么都不显示。
# 这个脚本把「必须被认出来」的标识符名字钉住：删了规则、改了关键词，这里先红。
#
# 用法: bash scripts/check-podcasts-identifiers.sh
# 依赖: swiftc（Xcode Command Line Tools 自带）

set -euo pipefail

cd "$(dirname "$0")/.."
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

cat > "$WORK_DIR/main.swift" <<'SWIFT'
import Foundation

var failures = 0

func expect(_ condition: Bool, _ message: String) {
    if condition {
        print("  ✓ \(message)")
    } else {
        print("  ✗ \(message)")
        failures += 1
    }
}

print("现有 identifier")
expect(PodcastsAXIdentifier.classify("podcasts.miniPlayer.contentView(isPlaying=true)") == .miniPlayerContent(playing: true), "contentView 播放中")
expect(PodcastsAXIdentifier.classify("podcasts.miniPlayer.contentView(isPlaying=false)") == .miniPlayerContent(playing: false), "contentView 已暂停")
expect(PodcastsAXIdentifier.classify("podcasts.miniPlayer.leadingTransportControl") == .transportLeading, "后退按钮")
expect(PodcastsAXIdentifier.classify("podcasts.miniPlayer.playbackTransportControl") == .transportPlayPause, "播放/暂停按钮")
expect(PodcastsAXIdentifier.classify("podcasts.miniPlayer.trailingTransportControl") == .transportTrailing, "前进按钮")
expect(PodcastsAXIdentifier.classify("podcasts.miniPlayer.metadataRegion") == .metadataRegion, "元数据区")
expect(PodcastsAXIdentifier.classify("podcasts.productPage.showTitle") == .showTitle, "节目名")
expect(PodcastsAXIdentifier.classify("podcasts.productPage.showProvider") == .showProvider, "发布者")
expect(PodcastsAXIdentifier.classify("podcasts.miniPlayer.artwork") == .artwork, "封面")
expect(PodcastsAXIdentifier.classify("podcasts.miniPlayer.subtitle") == .subtitle, "副标题")
expect(PodcastsAXIdentifier.classify("podcasts.shelfItem.episodeSingleShowList") == .episodeRow, "单集行")

print("Apple 改名后仍应识别")
expect(PodcastsAXIdentifier.classify("podcasts.NowPlaying.contentView(isPlaying=true)") == .miniPlayerContent(playing: true), "换命名空间")
expect(PodcastsAXIdentifier.classify("MiniPlayer.Transport.Playback") == .transportPlayPause, "换前缀 + 大小写")
expect(PodcastsAXIdentifier.classify("whatever.TransportLeading") == .transportLeading, "leading 关键词")
expect(PodcastsAXIdentifier.classify("x.replayButton.transportTrailing") == .transportTrailing, "trailing 关键词")

print("集合 ID 与播放标记")
expect(PodcastsAXIdentifier.classify("podcasts.shelfItem.showHeaderRegular(id=1234567)") == .showHeader(collectionID: 1234567), "showHeader 取到 id")
expect(PodcastsAXIdentifier.collectionID(in: "podcasts.shelfItem.showHeaderRegular(id=42)") == 42, "collectionID 解析")
expect(PodcastsAXIdentifier.playingFlag(in: "podcasts.miniPlayer.contentView(isPlaying=true)") == true, "isPlaying=true")
expect(PodcastsAXIdentifier.playingFlag(in: "podcasts.miniPlayer.contentView(isPlaying=false)") == false, "isPlaying=false")
expect(PodcastsAXIdentifier.playingFlag(in: "podcasts.miniPlayer.contentView") == nil, "没有 isPlaying 时返回 nil 而不是 false")
expect(PodcastsAXIdentifier.classify("") == nil, "空字符串不识别")

print("文本兜底过滤")
expect(PodcastsTextFilter.isPlausibleEpisodeTitle("第 42 期：我们聊聊独立开发") , "正常标题通过")
expect(!PodcastsTextFilter.isPlausibleEpisodeTitle("12:34"), "纯时间被排除")
expect(!PodcastsTextFilter.isPlausibleEpisodeTitle("-1:23"), "负数时间被排除")
expect(!PodcastsTextFilter.isPlausibleEpisodeTitle("1.5x"), "倍速被排除")
expect(!PodcastsTextFilter.isPlausibleEpisodeTitle("2×"), "倍速（× 号）被排除")
expect(!PodcastsTextFilter.isPlausibleEpisodeTitle("—— · ——"), "纯标点被排除")
expect(!PodcastsTextFilter.isPlausibleEpisodeTitle("迷你播放器插图"), "封面占位文字被排除")
expect(!PodcastsTextFilter.isPlausibleEpisodeTitle("一"), "过短被排除")
expect(!PodcastsTextFilter.isPlausibleEpisodeTitle(String(repeating: "长", count: 200)), "过长被排除")

print("")
if failures == 0 {
    print("全部通过")
} else {
    print("\(failures) 项失败")
    exit(1)
}
SWIFT

CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-/tmp/mtb-clang-cache}" \
SWIFT_MODULECACHE_PATH="${SWIFT_MODULECACHE_PATH:-/tmp/mtb-swift-cache}" \
swiftc -O \
    Sources/MagicTorchBar/PodcastsAXIdentifier.swift \
    "$WORK_DIR/main.swift" \
    -o "$WORK_DIR/check" 2>&1 | grep -E "error" && { echo "编译失败"; exit 1; }

"$WORK_DIR/check"
