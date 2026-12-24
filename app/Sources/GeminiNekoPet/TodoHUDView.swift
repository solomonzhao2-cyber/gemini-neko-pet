import AppKit
import NekoCore
import SwiftUI

/// 轻量日常待办暗色磨砂 HUD 视图（纯 @Observable，严禁使用 @State / @FocusState / @Entry）
struct TodoHUDView: View {
    @Bindable var viewModel: TodoHUDViewModel
    let callbacks: TodoHUDCallbacks

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private var filteredActiveItems: [TodoItem] {
        let active = viewModel.todoState.activeItems
        guard let filter = viewModel.selectedFilter else { return active }
        return active.filter { $0.category == filter }
    }

    private var completedTodayItems: [TodoItem] {
        let done = viewModel.todoState.completedTodayItems()
        guard let filter = viewModel.selectedFilter else { return done }
        return done.filter { $0.category == filter }
    }

    var body: some View {
        ZStack {
            NekoVisualEffectView(
                material: .hudWindow,
                blendingMode: .behindWindow,
                state: .active,
                forcedDark: true,
                isEmphasized: true
            )
            .ignoresSafeArea()

            LinearGradient(
                colors: [
                    Color(red: 0.44, green: 0.50, blue: 0.96).opacity(0.14),
                    Color.clear
                ],
                startPoint: .top,
                endPoint: .center
            )
            .allowsHitTesting(false)
            .ignoresSafeArea()

            VStack(spacing: 10) {
                headerSection
                composerSection
                listSection
                footerSection
            }
            .padding(.horizontal, 14)
            .padding(.top, 28)
            .padding(.bottom, 12)
        }
    }

    private var headerSection: some View {
        VStack(spacing: 8) {
            HStack(spacing: 9) {
                NekoAvatarBadge(
                    image: viewModel.avatarImage,
                    stage: viewModel.avatarStage,
                    size: 28,
                    cornerRadius: 8
                )
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text("今日待办")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.96))
                        Text("\(viewModel.todoState.pendingCount) 项进行中")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color(red: 0.72, green: 0.78, blue: 1.0))
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color(red: 0.44, green: 0.50, blue: 0.96).opacity(0.24)))
                    }
                    Text("勾选完成领星尘币 · 点 🍅 随时开启专注陪跑")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.56))
                }
                Spacer()
                Text("✦ \(viewModel.stardustCoins)")
                    .font(.system(size: 11.5, weight: .bold, design: .rounded))
                    .foregroundStyle(Color(red: 0.98, green: 0.85, blue: 0.46))
                    .monospacedDigit()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(Color.white.opacity(0.08)))
                    .overlay(Capsule().stroke(Color(red: 0.98, green: 0.85, blue: 0.46).opacity(0.28), lineWidth: 0.8))
            }

            HStack(spacing: 6) {
                filterPill(title: "全部", category: nil)
                ForEach(TodoCategory.allCases) { cat in
                    filterPill(title: cat.displayName, category: cat)
                }
                Spacer()
            }
        }
    }

    private func filterPill(title: String, category: TodoCategory?) -> some View {
        let selected = viewModel.selectedFilter == category
        return Button {
            viewModel.selectedFilter = category
            if let category {
                viewModel.draftCategory = category
            }
        } label: {
            Text(title)
                .font(.system(size: 11, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? .white : .white.opacity(0.64))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    Capsule().fill(
                        selected
                            ? Color(red: 0.46, green: 0.52, blue: 0.96).opacity(0.42)
                            : Color.white.opacity(0.06)
                    )
                )
                .overlay(
                    Capsule().stroke(
                        selected
                            ? Color(red: 0.68, green: 0.75, blue: 1.0).opacity(0.55)
                            : Color.white.opacity(0.09),
                        lineWidth: 0.8
                    )
                )
        }
        .buttonStyle(.plain)
    }

    private var composerSection: some View {
        VStack(spacing: 7) {
            HStack(spacing: 8) {
                TextField("写下一件今天想搞定的事，回车立即添加…", text: $viewModel.draftTitle)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white.opacity(0.95))
                    .onSubmit {
                        submitDraft()
                    }

                Button {
                    submitDraft()
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(
                            canSubmitDraft
                                ? Color(red: 0.62, green: 0.68, blue: 1.0)
                                : Color.white.opacity(0.24)
                        )
                }
                .buttonStyle(.plain)
                .disabled(!canSubmitDraft)
                .help("添加待办（回车）")
            }

            HStack(spacing: 6) {
                Menu {
                    ForEach(TodoCategory.allCases) { cat in
                        Button {
                            viewModel.draftCategory = cat
                        } label: {
                            Label(cat.displayName, systemImage: cat.systemImage)
                        }
                    }
                } label: {
                    Label(viewModel.draftCategory.displayName, systemImage: viewModel.draftCategory.systemImage)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.78))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Button {
                    viewModel.draftPriority.toggle()
                } label: {
                    Label(viewModel.draftPriority ? "重要" : "普通", systemImage: viewModel.draftPriority ? "star.fill" : "star")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(
                            viewModel.draftPriority
                                ? Color(red: 0.99, green: 0.84, blue: 0.42)
                                : .white.opacity(0.68)
                        )
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            Capsule().fill(
                                viewModel.draftPriority
                                    ? Color(red: 0.99, green: 0.84, blue: 0.42).opacity(0.18)
                                    : Color.white.opacity(0.08)
                            )
                        )
                }
                .buttonStyle(.plain)

                Menu {
                    Button("不设提醒") { viewModel.draftReminderMinutes = 0 }
                    Divider()
                    Button("15 分钟后轻提醒") { viewModel.draftReminderMinutes = 15 }
                    Button("30 分钟后轻提醒") { viewModel.draftReminderMinutes = 30 }
                    Button("1 小时后轻提醒") { viewModel.draftReminderMinutes = 60 }
                    Button("2 小时后轻提醒") { viewModel.draftReminderMinutes = 120 }
                } label: {
                    Label(
                        reminderMinutesLabel(viewModel.draftReminderMinutes),
                        systemImage: viewModel.draftReminderMinutes > 0 ? "bell.badge.fill" : "bell"
                    )
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(
                        viewModel.draftReminderMinutes > 0
                            ? Color(red: 0.56, green: 0.88, blue: 1.0)
                            : .white.opacity(0.68)
                    )
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        Capsule().fill(
                            viewModel.draftReminderMinutes > 0
                                ? Color(red: 0.36, green: 0.74, blue: 0.98).opacity(0.20)
                                : Color.white.opacity(0.08)
                        )
                    )
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Spacer()
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 0.9)
        )
    }

    private var listSection: some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                if filteredActiveItems.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(Color(red: 0.68, green: 0.74, blue: 1.0).opacity(0.75))
                        Text("今天清单很清爽 ✦")
                            .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.84))
                        Text("记一条小目标，勾选完成就能给猫娘攒星尘币喵～")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.50))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 34)
                } else {
                    ForEach(filteredActiveItems) { item in
                        todoRow(item)
                    }
                }

                if !completedTodayItems.isEmpty {
                    completedSection
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func todoRow(_ item: TodoItem) -> some View {
        let isFocused = viewModel.pomodoro.isActive && viewModel.pomodoro.focusTaskTitle == item.title
        let isHovered = viewModel.hoveredRowID == item.id

        return HStack(spacing: 9) {
            Button {
                callbacks.onToggleCompleted(item.id)
            } label: {
                Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(
                        item.isCompleted
                            ? Color(red: 0.45, green: 0.88, blue: 0.62)
                            : (item.isPriority ? Color(red: 0.99, green: 0.84, blue: 0.42) : .white.opacity(0.48))
                    )
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    if item.isPriority && !item.isCompleted {
                        Image(systemName: "star.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(Color(red: 0.99, green: 0.84, blue: 0.42))
                    }
                    Text(item.title)
                        .font(.system(size: 12.5, weight: item.isCompleted ? .regular : .medium))
                        .foregroundStyle(item.isCompleted ? .white.opacity(0.42) : .white.opacity(0.94))
                        .strikethrough(item.isCompleted, color: .white.opacity(0.38))
                        .lineLimit(2)
                }

                HStack(spacing: 6) {
                    Text(item.category.displayName)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.white.opacity(0.07)))

                    if !item.isCompleted, let remindAt = item.remindAt {
                        Menu {
                            Button("15 分钟后") { callbacks.onUpdateReminder(item.id, Date().addingTimeInterval(15 * 60)) }
                            Button("30 分钟后") { callbacks.onUpdateReminder(item.id, Date().addingTimeInterval(30 * 60)) }
                            Button("1 小时后") { callbacks.onUpdateReminder(item.id, Date().addingTimeInterval(60 * 60)) }
                            Divider()
                            Button("取消提醒") { callbacks.onUpdateReminder(item.id, nil) }
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: item.reminderFired ? "bell.slash" : "bell.fill")
                                    .font(.system(size: 8.5))
                                Text(Self.timeFormatter.string(from: remindAt))
                                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            }
                            .foregroundStyle(
                                item.reminderFired
                                    ? .white.opacity(0.38)
                                    : Color(red: 0.56, green: 0.88, blue: 1.0)
                            )
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    } else if !item.isCompleted && isHovered {
                        Menu {
                            Button("15 分钟后提醒") { callbacks.onUpdateReminder(item.id, Date().addingTimeInterval(15 * 60)) }
                            Button("30 分钟后提醒") { callbacks.onUpdateReminder(item.id, Date().addingTimeInterval(30 * 60)) }
                            Button("1 小时后提醒") { callbacks.onUpdateReminder(item.id, Date().addingTimeInterval(60 * 60)) }
                        } label: {
                            Image(systemName: "bell.badge.plus")
                                .font(.system(size: 10))
                                .foregroundStyle(.white.opacity(0.50))
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }
                }
            }

            Spacer(minLength: 4)

            if !item.isCompleted {
                Button {
                    callbacks.onFocusTodo(item)
                } label: {
                    HStack(spacing: 3) {
                        Text("🍅")
                            .font(.system(size: 11))
                        if isFocused, let badge = viewModel.pomodoro.badgeText {
                            Text(badge.replacingOccurrences(of: "🍅 ", with: ""))
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.white)
                        }
                    }
                    .padding(.horizontal, isFocused ? 7 : 6)
                    .padding(.vertical, 3.5)
                    .background(
                        Capsule().fill(
                            isFocused
                                ? Color(red: 0.46, green: 0.52, blue: 0.96).opacity(0.55)
                                : Color.white.opacity(isHovered ? 0.14 : 0.07)
                        )
                    )
                }
                .buttonStyle(.plain)
                .help(isFocused ? "当前正在番茄钟专注此待办" : "一键番茄钟专注此待办")

                if isHovered {
                    Button {
                        callbacks.onTogglePriority(item.id)
                    } label: {
                        Image(systemName: item.isPriority ? "star.fill" : "star")
                            .font(.system(size: 11))
                            .foregroundStyle(item.isPriority ? Color(red: 0.99, green: 0.84, blue: 0.42) : .white.opacity(0.48))
                    }
                    .buttonStyle(.plain)
                    .help("切换重要星标")
                }
            }

            if isHovered || item.isCompleted {
                Button {
                    callbacks.onDelete(item.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.38))
                }
                .buttonStyle(.plain)
                .help("删除待办")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(
                    isFocused
                        ? Color(red: 0.44, green: 0.50, blue: 0.96).opacity(0.18)
                        : Color.white.opacity(isHovered ? 0.09 : 0.05)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(
                    isFocused
                        ? Color(red: 0.68, green: 0.74, blue: 1.0).opacity(0.45)
                        : Color.white.opacity(0.08),
                    lineWidth: 0.8
                )
        )
        .onHover { hovering in
            if hovering {
                viewModel.hoveredRowID = item.id
            } else if viewModel.hoveredRowID == item.id {
                viewModel.hoveredRowID = nil
            }
        }
    }

    private var completedSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                viewModel.showCompletedSection.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: viewModel.showCompletedSection ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                    Text("今日已完成（\(completedTodayItems.count)）")
                        .font(.system(size: 11, weight: .semibold))
                    Spacer()
                }
                .foregroundStyle(.white.opacity(0.55))
                .padding(.top, 8)
                .padding(.horizontal, 4)
            }
            .buttonStyle(.plain)

            if viewModel.showCompletedSection {
                ForEach(completedTodayItems) { item in
                    todoRow(item)
                }
            }
        }
    }

    private var footerSection: some View {
        let used = viewModel.todoState.rewardsUsedToday()
        return HStack(spacing: 8) {
            if viewModel.pomodoro.isActive {
                let focusText = viewModel.pomodoro.focusTaskTitle.map { "攻克：\($0)" } ?? "专注中"
                Text("\(viewModel.pomodoro.badgeText ?? "🍅") · \(focusText)")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color(red: 0.78, green: 0.84, blue: 1.0))
                    .lineLimit(1)
            } else {
                Text("未完成项次日温和顺延 · 零逾期惩罚")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
            }
            Spacer()
            Text("今日奖励 \(used)/\(TodoState.defaultDailyRewardLimit) ✦")
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(Color(red: 0.98, green: 0.85, blue: 0.46).opacity(0.86))
        }
        .padding(.top, 4)
        .padding(.horizontal, 2)
    }

    private var canSubmitDraft: Bool {
        !TodoItem.normalizeTitle(viewModel.draftTitle).isEmpty
    }

    private func submitDraft() {
        let clean = TodoItem.normalizeTitle(viewModel.draftTitle)
        guard !clean.isEmpty else { return }
        let remindAt: Date? = viewModel.draftReminderMinutes > 0
            ? Date().addingTimeInterval(TimeInterval(viewModel.draftReminderMinutes * 60))
            : nil
        callbacks.onAdd(clean, viewModel.draftCategory, viewModel.draftPriority, remindAt)
        viewModel.draftTitle = ""
        viewModel.draftPriority = false
        viewModel.draftReminderMinutes = 0
    }

    private func reminderMinutesLabel(_ mins: Int) -> String {
        switch mins {
        case 15: return "15分后"
        case 30: return "30分后"
        case 60: return "1小时后"
        case 120: return "2小时后"
        default: return "轻提醒"
        }
    }
}
