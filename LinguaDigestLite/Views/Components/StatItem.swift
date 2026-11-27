//
//  StatItem.swift
//  LinguaDigestLite
//
//  Extracted from VocabularyListView.swift
//

import SwiftUI

/// 统计项
struct StatItem: View {
    let title: String
    let value: Int
    let color: Color
    /// P1-05: 可选点击动作；提供时渲染为按钮，用于打开对应筛选列表
    var action: (() -> Void)? = nil

    var body: some View {
        content
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .modifier(OptionalTapModifier(action: action))
    }

    private var content: some View {
        VStack(spacing: 4) {
            Text("\(value)")
                .font(.headline)
                .foregroundColor(color)

            Text(title)
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }
}

/// P1-05: 只有存在 action 时才附加点击手势，避免无谓的可点击语义
private struct OptionalTapModifier: ViewModifier {
    let action: (() -> Void)?

    func body(content: Content) -> some View {
        if let action {
            AnyView(content.onTapGesture(perform: action))
        } else {
            AnyView(content)
        }
    }
}
