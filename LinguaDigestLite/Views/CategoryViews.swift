//
//  CategoryViews.swift
//  LinguaDigestLite
//
//  Extracted from VocabularyListView.swift
//

import SwiftUI

/// 分类列表视图
struct CategoryListView: View {
    @ObservedObject var viewModel: VocabularyViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var showingAddCategory: Bool = false
    /// P1-05: 正在编辑的分类（nil 表示新建）
    @State private var editingCategory: VocabularyCategory?

    var body: some View {
        NavigationStack {
            List {
                ForEach(viewModel.categories, id: \.id) { category in
                    Button {
                        viewModel.selectCategory(category)
                        dismiss()
                    } label: {
                        HStack {
                            Image(systemName: category.icon)
                                .foregroundColor(Color(hex: category.color))
                                .frame(width: 30)

                            VStack(alignment: .leading) {
                                Text(category.name)
                                    .font(.headline)
                                    .foregroundColor(.primary)

                                if let description = category.description {
                                    Text(description)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                            }

                            Spacer()

                            Text("\(viewModel.vocabularyCountForCategory(category))")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color(hex: category.color).opacity(0.2))
                                .cornerRadius(8)

                            if viewModel.selectedCategory?.id == category.id {
                                Image(systemName: "checkmark")
                                    .foregroundColor(.blue)
                            }
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        if !category.isDefault {
                            Button(role: .destructive) {
                                viewModel.deleteCategory(category)
                            } label: {
                                Label(L("common.delete"), systemImage: "trash")
                            }

                            Button {
                                // P1-05: 补全编辑分类（默认分类如“全部”不可编辑）
                                editingCategory = category
                            } label: {
                                Label(L("common.edit"), systemImage: "pencil")
                            }
                            .tint(.blue)
                        }
                    }
                }
            }
            .navigationTitle(L("nav.selectCategory"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(L("common.close")) {
                        dismiss()
                    }
                }

                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        editingCategory = nil
                        showingAddCategory = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .sheet(isPresented: $showingAddCategory, onDismiss: {
                viewModel.loadCategories()
            }) {
                AddCategoryView(viewModel: viewModel)
            }
            // P1-05: 编辑分类 Sheet（传入待编辑分类）
            .sheet(item: $editingCategory) { category in
                AddCategoryView(viewModel: viewModel, editingCategory: category)
            }
            .onAppear {
                viewModel.loadCategories()
            }
        }
    }
}

/// 添加 / 编辑分类视图
struct AddCategoryView: View {
    @ObservedObject var viewModel: VocabularyViewModel
    @Environment(\.dismiss) private var dismiss
    /// P1-05: 传入待编辑分类，nil 时为新建模式
    let editingCategory: VocabularyCategory?

    @State private var name: String = ""
    @State private var description: String = ""
    @State private var selectedColor: String = "#007AFF"
    @State private var selectedIcon: String = "folder"

    init(viewModel: VocabularyViewModel, editingCategory: VocabularyCategory? = nil) {
        self.viewModel = viewModel
        self.editingCategory = editingCategory
        _name = State(initialValue: editingCategory?.name ?? "")
        _description = State(initialValue: editingCategory?.description ?? "")
        _selectedColor = State(initialValue: editingCategory?.color ?? "#007AFF")
        _selectedIcon = State(initialValue: editingCategory?.icon ?? "folder")
    }

    private var isEditing: Bool { editingCategory != nil }

    var body: some View {
        NavigationStack {
            Form {
                Section(L("section.categoryInfo")) {
                    TextField(L("category.namePlaceholder"), text: $name)
                    TextField(L("category.descPlaceholder"), text: $description)
                }

                Section(L("section.color")) {
                    // P1-05: 颜色圆点放入横向滚动视图，避免小屏溢出
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(VocabularyCategory.availableColors, id: \.hex) { color in
                                Button {
                                    selectedColor = color.hex
                                } label: {
                                    Circle()
                                        .fill(Color(hex: color.hex))
                                        .frame(width: 30, height: 30)
                                        .overlay(
                                            Circle()
                                                .stroke(Color.white, lineWidth: selectedColor == color.hex ? 3 : 0)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                Section(L("section.icon")) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(VocabularyCategory.availableIcons, id: \.self) { icon in
                                Button {
                                    selectedIcon = icon
                                } label: {
                                    Image(systemName: icon)
                                        .font(.title2)
                                        .frame(width: 40, height: 40)
                                        .background(selectedIcon == icon ? Color.blue.opacity(0.2) : Color.clear)
                                        .cornerRadius(8)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                Section {
                    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let trimmedDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
                    Button {
                        guard !trimmedName.isEmpty else { return }
                        if let editing = editingCategory {
                            // P1-05: 编辑模式保留原有 id / createdAt / isDefault / order
                            var updated = editing
                            updated.name = trimmedName
                            updated.description = trimmedDescription.isEmpty ? nil : trimmedDescription
                            updated.color = selectedColor
                            updated.icon = selectedIcon
                            viewModel.updateCategory(updated)
                        } else {
                            viewModel.addCategory(
                                name: trimmedName,
                                description: trimmedDescription.isEmpty ? nil : trimmedDescription,
                                color: selectedColor,
                                icon: selectedIcon
                            )
                        }
                        dismiss()
                    } label: {
                        HStack {
                            Spacer()
                            Text(isEditing ? L("common.save") : L("action.createCategory"))
                                .fontWeight(.semibold)
                            Spacer()
                        }
                    }
                    .disabled(trimmedName.isEmpty)
                }
            }
            .navigationTitle(isEditing ? L("nav.editCategory") : L("nav.newCategory"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(L("common.cancel")) {
                        dismiss()
                    }
                }
            }
        }
    }
}

/// P1-05: 生词移动分类 Sheet（多选分类，主分类取第一个勾选）
struct MoveVocabularySheet: View {
    @ObservedObject var viewModel: VocabularyViewModel
    let vocabulary: Vocabulary
    @Environment(\.dismiss) private var dismiss
    @State private var selectedIds: Set<UUID> = []

    init(viewModel: VocabularyViewModel, vocabulary: Vocabulary) {
        self.viewModel = viewModel
        self.vocabulary = vocabulary
        let existingIds = vocabulary.categoryIds.isEmpty
            ? (vocabulary.categoryId.map { [$0] } ?? [])
            : vocabulary.categoryIds
        _selectedIds = State(initialValue: Set(existingIds))
    }

    private var selectableCategories: [VocabularyCategory] {
        viewModel.categories.filter { !$0.isAllCategory }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(selectableCategories, id: \.id) { category in
                    Button {
                        toggle(category.id)
                    } label: {
                        HStack {
                            Image(systemName: category.icon)
                                .foregroundColor(Color(hex: category.color))
                            Text(category.name)
                                .foregroundColor(.primary)
                            Spacer()
                            if selectedIds.contains(category.id) {
                                Image(systemName: "checkmark")
                                    .foregroundColor(.blue)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .navigationTitle(L("action.move"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(L("common.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(L("common.save")) {
                        viewModel.moveVocabulary(vocabulary, to: Array(selectedIds))
                        dismiss()
                    }
                }
            }
        }
    }

    private func toggle(_ id: UUID) {
        if selectedIds.contains(id) {
            selectedIds.remove(id)
        } else {
            selectedIds.insert(id)
        }
    }
}
