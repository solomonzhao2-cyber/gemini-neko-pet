import NekoCore
import Observation
import SwiftUI

/// 轻聊记忆的唯一持有者：聊天窗与设置页共用，任何改动立即落盘
@MainActor
@Observable
final class ChatMemoryModel {
    private(set) var memory: QuickChatMemory
    // 设置页的输入草稿；CLT 环境没有 SwiftUIMacros，视图里不能用 @State
    var newText = ""
    var addNotice = ""
    var confirmingClear = false
    private var drafts: [UUID: String] = [:]
    private let store: QuickChatMemoryStore

    init(store: QuickChatMemoryStore = QuickChatMemoryStore()) {
        self.store = store
        self.memory = store.load()
    }

    func update(_ change: (inout QuickChatMemory) -> Void) {
        var next = memory
        change(&next)
        guard next != memory else { return }
        memory = next
        store.save(next)
    }

    func draft(for item: QuickChatMemoryItem) -> String { drafts[item.id] ?? item.text }

    func setDraft(_ text: String, for item: QuickChatMemoryItem) { drafts[item.id] = text }

    func commitDraft(id: UUID) {
        guard let text = drafts.removeValue(forKey: id) else { return }
        // 改成像密码 / 号码的内容不收，恢复原文
        guard !QuickChatMemory.looksSensitive(text) else {
            addNotice = Self.sensitiveNotice
            return
        }
        addNotice = ""
        update { $0.edit(id: id, text: text) }
    }

    func remove(id: UUID) {
        drafts[id] = nil
        update { $0.remove(id: id) }
    }

    func addNew() {
        let text = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard !QuickChatMemory.looksSensitive(text) else {
            addNotice = Self.sensitiveNotice
            return
        }
        update { $0.remember(text) }
        newText = ""
        addNotice = ""
    }

    private static let sensitiveNotice = "看起来像密码、证件或号码，为安全起见不记"

    /// 应用一条回复里的记忆标签；numbers 对应发送时提示词里的编号，用 sentItems 还原避免中途增删错位。返回新记住的要点
    func apply(remembers: [String], forgetNumbers: [Int], sentItems: [QuickChatMemoryItem]) -> [String] {
        var added: [String] = []
        update { memory in
            for n in Set(forgetNumbers) where sentItems.indices.contains(n - 1) {
                memory.remove(id: sentItems[n - 1].id)
            }
            for text in remembers.prefix(2) where memory.remember(text) {
                added.append(memory.items.last?.text ?? text)
            }
        }
        return added
    }
}

struct ChatMemoryCard: View {
    let characterTitle: String
    let isEnabled: Bool
    let isRemote: Bool
    @Bindable var model: ChatMemoryModel
    let onToggle: () -> Void

    var body: some View {
        SettingsSectionCard(title: "\(characterTitle) 的记忆") {
            NekoFormRow(
                title: "记住聊天里的要点",
                subtitle: isRemote
                    ? "只记要点、存在本机；开启时会随聊天发给你配置的远程模型，关闭后不记也不发"
                    : "只记要点、存在本机；当前模型也在本机运行，内容不会离开这台电脑"
            ) {
                Toggle("", isOn: Binding(get: { isEnabled }, set: { _ in onToggle() }))
                    .labelsHidden()
                    .toggleStyle(.switch)
            }

            NekoFormDivider()

            if model.memory.items.isEmpty {
                Text("还什么都没记住。和她聊聊你的称呼、喜好或最近在忙的事吧。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(spacing: 6) {
                    ForEach(model.memory.items.reversed()) { item in
                        ChatMemoryRow(item: item, model: model)
                    }
                }
            }

            HStack(spacing: 8) {
                TextField("手动加一条，如：喜欢喝冰美式", text: $model.newText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5))
                    .onSubmit(model.addNew)
                NekoSubtleButton(title: "添加", systemImage: "plus", action: model.addNew)
            }

            HStack {
                Text(model.addNotice.isEmpty ? "已记 \(model.memory.items.count)/\(QuickChatMemory.maxItems) 条，满了会忘掉最旧的" : model.addNotice)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Spacer()
                NekoSubtleButton(title: "全部忘掉…", isDisabled: model.memory.items.isEmpty) { model.confirmingClear = true }
            }
            .confirmationDialog("让 \(characterTitle) 忘掉全部 \(model.memory.items.count) 条记忆？", isPresented: $model.confirmingClear) {
                Button("全部忘掉", role: .destructive) { model.update { $0.removeAll() } }
                Button("取消", role: .cancel) {}
            } message: {
                Text("删除后无法恢复。")
            }
        }
    }
}

private struct ChatMemoryRow: View {
    let item: QuickChatMemoryItem
    let model: ChatMemoryModel

    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            TextField("", text: Binding(get: { model.draft(for: item) }, set: { model.setDraft($0, for: item) }))
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5))
                .focused($focused)
                .onSubmit { model.commitDraft(id: item.id) }
                .onChange(of: focused) { _, now in
                    if !now { model.commitDraft(id: item.id) }
                }
                .accessibilityLabel("记忆内容")
            Text(item.updatedAt, format: .dateTime.month().day())
                .font(.system(size: 10.5))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .fixedSize()
            Button(action: { model.remove(id: item.id) }) {
                Image(systemName: "trash")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("忘掉这一条")
            .accessibilityLabel("忘掉这一条")
        }
    }
}
