import Foundation

/// Deterministic sample content used by the app shell, tests and snapshots.
///
/// Keeping fixtures in the library (not in the app) means layout and rendering can be
/// exercised headlessly, which is what makes agent-driven development verifiable.
public enum SampleDocument {
    public static func productPlan() -> MindMapDocument {
        let root = Topic(
            "Mac 原生思维导图",
            children: [
                Topic("为什么做", children: [
                    Topic("XMind 680 MB"),
                    Topic("启动慢、要登录"),
                    Topic("订阅疲劳"),
                ]),
                Topic("核心体验", children: [
                    Topic("0.4 秒冷启动"),
                    Topic("全键盘操作"),
                    Topic("文件即真相"),
                ]),
                Topic("技术路线", children: [
                    Topic("SwiftUI 外壳"),
                    Topic("Core Graphics 自绘"),
                    Topic("NSTextView 编辑"),
                ]),
                Topic("不做什么", children: [
                    Topic("账号 / 云同步"),
                    Topic("AI / 协作"),
                ]),
            ]
        )

        let sheet = Sheet(title: "产品规划", root: root)
        return MindMapDocument(sheets: [sheet])
    }

    /// A wider tree for performance smoke tests (≈1k topics).
    public static func wideTree(branches: Int = 10, childrenPerBranch: Int = 10, leavesPerChild: Int = 9) -> Topic {
        let children = (0 ..< branches).map { branch in
            Topic("分支 \(branch + 1)", children: (0 ..< childrenPerBranch).map { child in
                Topic("节点 \(branch + 1).\(child + 1)", children: (0 ..< leavesPerChild).map { leaf in
                    Topic("叶子 \(branch + 1).\(child + 1).\(leaf + 1)")
                })
            })
        }
        return Topic("根节点", children: children)
    }
}
