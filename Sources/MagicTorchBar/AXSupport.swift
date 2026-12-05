import ApplicationServices
import AppKit

/// macOS 辅助功能（AX）API 的低层原语。
///
/// 单独抽出来是因为这套调用全是 `CFTypeRef` 拆箱 + 判 `AXError`，
/// 写在业务代码里既难读又容易漏判。调用方只关心「拿不拿得到」。
enum AXSupport {
    static func children(of element: AXUIElement) -> [AXUIElement]? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success,
              let array = value as? [AXUIElement] else {
            return nil
        }
        return array
    }

    static func string(_ element: AXUIElement, attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value as? String
    }

    static func bool(_ element: AXUIElement, attribute: String) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value as? Bool
    }

    /// 一个节点的可读文本：描述 → 标题 → 值，取第一个非空的。
    static func bestText(_ element: AXUIElement) -> String {
        for attribute in [kAXDescriptionAttribute, kAXTitleAttribute, kAXValueAttribute] {
            if let text = string(element, attribute: attribute)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty {
                return text
            }
        }
        return ""
    }

    /// 深度优先遍历。`visited` 由调用方持有，用于跨多棵子树共享节点预算。
    static func traverse(
        element: AXUIElement,
        depth: Int,
        maxDepth: Int,
        visited: inout Int,
        maxNodes: Int,
        visitor: (AXUIElement) -> Void
    ) {
        guard depth <= maxDepth, visited < maxNodes else { return }
        visited += 1
        visitor(element)
        guard let kids = children(of: element) else { return }
        for kid in kids {
            traverse(element: kid, depth: depth + 1, maxDepth: maxDepth, visited: &visited, maxNodes: maxNodes, visitor: visitor)
        }
    }

    static func press(_ element: AXUIElement) -> Bool {
        AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
    }
}
