import Foundation
import Testing
@testable import NekoCore

@Suite("Phase 3B：日常待办防刷经济、容错持久化、轻提醒与番茄钟联动测试")
struct TodoStoreTests {
    @Test("勾选完成终身单次发奖防反复刷币，并强制每日 8 条领奖上限且取消勾选零惩罚")
    func rewardClaimedLockAndDailyCap() throws {
        let base = Date(timeIntervalSince1970: 1_760_000_000)
        var state = TodoState.empty
        let added = state.addItem(title: "写完 Phase 3B 待办单测", category: .coding, isPriority: true, now: base)
        let item = try #require(added)

        // 1. 首次勾选发奖
        let firstRaw = state.toggleCompleted(id: item.id, now: base)
        let first = try #require(firstRaw)
        #expect(first.becameCompleted == true)
        #expect(first.shouldGrantEconomyReward == true)
        #expect(first.item.rewardClaimed == true)
        #expect(first.dailyRewardsUsed == 1)

        // 2. 取消勾选不回收，再次勾选不再发奖
        let uncheckRaw = state.toggleCompleted(id: item.id, now: base.addingTimeInterval(5))
        let uncheck = try #require(uncheckRaw)
        #expect(uncheck.becameCompleted == false)
        #expect(uncheck.shouldGrantEconomyReward == false)
        #expect(uncheck.item.rewardClaimed == true)

        let recheckRaw = state.toggleCompleted(id: item.id, now: base.addingTimeInterval(10))
        let recheck = try #require(recheckRaw)
        #expect(recheck.becameCompleted == true)
        #expect(recheck.shouldGrantEconomyReward == false)
        #expect(recheck.dailyRewardsUsed == 1)

        // 3. 当日刷到第 8 条仍发奖，第 9 条触顶不刷币但照常标记完成
        for i in 2...8 {
            let nextRaw = state.addItem(title: "任务 \(i)", now: base.addingTimeInterval(Double(i)))
            let next = try #require(nextRaw)
            let outRaw = state.toggleCompleted(id: next.id, now: base.addingTimeInterval(Double(i + 20)))
            let out = try #require(outRaw)
            #expect(out.shouldGrantEconomyReward == true)
            #expect(out.hitDailyRewardCap == false)
        }
        let ninthRaw = state.addItem(title: "第 9 条任务", now: base.addingTimeInterval(100))
        let ninth = try #require(ninthRaw)
        let ninthOutRaw = state.toggleCompleted(id: ninth.id, now: base.addingTimeInterval(120))
        let ninthOut = try #require(ninthOutRaw)
        #expect(ninthOut.becameCompleted == true)
        #expect(ninthOut.shouldGrantEconomyReward == false)
        #expect(ninthOut.hitDailyRewardCap == true)
        #expect(ninthOut.dailyRewardsUsed == 8)

        // 4. 次日额度自动刷新
        let nextDay = base.addingTimeInterval(86400 + 60)
        let tomorrowRaw = state.addItem(title: "明日新任务", now: nextDay)
        let tomorrowItem = try #require(tomorrowRaw)
        let tomorrowOutRaw = state.toggleCompleted(id: tomorrowItem.id, now: nextDay.addingTimeInterval(10))
        let tomorrowOut = try #require(tomorrowOutRaw)
        #expect(tomorrowOut.shouldGrantEconomyReward == true)
        #expect(tomorrowOut.dailyRewardsUsed == 1)
    }

    @Test("轻提醒到期单条直出、休眠过期超 30 分钟或多条同时到期自动合并防风暴，改时间重置触发态")
    func dueRemindersSingleMergedAndStaleStormGuard() throws {
        let base = Date(timeIntervalSince1970: 1_760_100_000)
        var state = TodoState.empty
        let t1Raw = state.addItem(title: "喝水拉伸", remindAt: base.addingTimeInterval(600), now: base)
        let t1 = try #require(t1Raw)
        let t2Raw = state.addItem(title: "提 PR 审核", remindAt: base.addingTimeInterval(1200), now: base)
        let t2 = try #require(t2Raw)

        // 未到点不触发
        let beforeDue = state.evaluateDueReminders(now: base.addingTimeInterval(599))
        #expect(beforeDue == .none)

        // 单条准点触发
        let single = state.evaluateDueReminders(now: base.addingTimeInterval(605))
        guard case let .single(fired) = single else {
            Issue.record("预期触发单条提醒，实际：\(single)")
            return
        }
        #expect(fired.id == t1.id)
        // 再次巡检不重复触发
        let dupCheck = state.evaluateDueReminders(now: base.addingTimeInterval(610))
        #expect(dupCheck == .none)

        // 修改提醒时间重置 reminderFired
        _ = state.updateReminder(id: t1.id, remindAt: base.addingTimeInterval(1210))
        // 模拟合盖休眠 2 小时后醒来：两条均已过期，合并为单条温和摘要
        let merged = state.evaluateDueReminders(now: base.addingTimeInterval(9000))
        guard case let .mergedSummary(items) = merged else {
            Issue.record("预期休眠后合并摘要，实际：\(merged)")
            return
        }
        #expect(items.count == 2)
        #expect(Set(items.map(\.id)) == Set([t1.id, t2.id]))

        // 已完成项不再触发提醒
        let t3Raw = state.addItem(title: "已提前做完", remindAt: base.addingTimeInterval(10_000), now: base)
        let t3 = try #require(t3Raw)
        _ = state.toggleCompleted(id: t3.id, now: base.addingTimeInterval(9500))
        let completedCheck = state.evaluateDueReminders(now: base.addingTimeInterval(10_050))
        #expect(completedCheck == .none)
    }

    @Test("todos.json 按元素容错解码不丢好数据，整文件损毁走最多 3 份 .corrupt 备份，且自动裁剪 7 天前已完成")
    func failableElementDecodeCorruptBackupAndPrune() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("neko-todo-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileURL = dir.appendingPathComponent("todos.json")
        let store = TodoStore(fileURL: fileURL)

        // 1. 单条损坏（空标题）+ 缺失未来字段/未知分类时，保留有效条目不整体判坏
        let partialJSON = """
        {
          "items": [
            { "title": "保留下来的好待办", "category": "future_unknown_cat" },
            { "title": "   " }
          ]
        }
        """
        try Data(partialJSON.utf8).write(to: fileURL)
        let recovered = store.load()
        #expect(recovered.items.count == 1)
        #expect(recovered.items[0].title == "保留下来的好待办")
        #expect(recovered.items[0].category == .today)

        // 2. 整文件损毁触发最多 3 份 .corrupt 备份
        for _ in 0..<5 {
            try Data("{broken json".utf8).write(to: fileURL)
            let empty = store.load()
            #expect(empty.items.isEmpty)
        }
        let entries = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        let corrupts = entries.filter { $0.hasPrefix("todos.json.corrupt.") }
        #expect(corrupts.count == 3)

        // 3. 超过 7 天的已完成条目自动滚动清理，未完成项温和顺延保留
        let now = Date(timeIntervalSince1970: 1_760_500_000)
        let oldDate = now.addingTimeInterval(-10 * 86400)
        var state = TodoState(items: [
            TodoItem(title: "10 天前未完成（顺延保留）", isCompleted: false, createdAt: oldDate),
            TodoItem(title: "10 天前已完成（滚动清理）", isCompleted: true, rewardClaimed: true, createdAt: oldDate, completedAt: oldDate),
            TodoItem(title: "今日已完成（保留）", isCompleted: true, rewardClaimed: true, createdAt: now, completedAt: now)
        ])
        state.pruneOldCompleted(now: now)
        #expect(state.items.count == 2)
        #expect(state.activeItems.count == 1)
        #expect(state.completedTodayItems(now: now).count == 1)
    }

    @Test("待办与番茄钟无损联动、奖励不污染 AI 任务计数、轻提醒进入 20 条历史与轻聊回环摘要")
    func todoPomodoroRewardReminderAndContextIntegration() {
        let base = Date(timeIntervalSince1970: 1_760_200_000)
        let store = PetStateStore(config: AppConfig(growthXP: 10), careState: CareState(stardustCoins: 30, intimacy: 0, totalTasksRewarded: 4))

        // 1. 空闲时一键专注启动番茄钟并绑定任务名
        let focus1 = store.focusTodoTask(title: "修复并发死锁", now: base)
        #expect(focus1.snapshot.pomodoro.phase == .focusing)
        #expect(focus1.snapshot.pomodoro.focusTaskTitle == "修复并发死锁")
        let endDate1 = focus1.snapshot.pomodoro.endDate

        // 2. 运行中切换专注另一条待办：不重置已有倒计时
        let focus2 = store.focusTodoTask(title: "补充单测覆盖", now: base.addingTimeInterval(120))
        #expect(focus2.snapshot.pomodoro.phase == .focusing)
        #expect(focus2.snapshot.pomodoro.focusTaskTitle == "补充单测覆盖")
        #expect(focus2.snapshot.pomodoro.endDate == endDate1)

        // 3. 轻聊回环上下文自动附带当前专注待办
        let ctx = store.quickChatContextSnapshot(now: base.addingTimeInterval(130))
        #expect(ctx.focusTaskTitle == "补充单测覆盖")
        #expect(ctx.formattedContextNote()?.contains("当前专注待办：补充单测覆盖") == true)

        // 4. 完成待办发奖（+10 币、+6 亲密、+10 XP）且不改写 AI totalTasksRewarded
        let reward = store.rewardTodoCompletion(title: "补充单测覆盖", grantEconomyReward: true, hitDailyCap: false, now: base.addingTimeInterval(140))
        #expect(reward.snapshot.care.stardustCoins == 40)
        #expect(reward.snapshot.care.intimacy == 6)
        #expect(reward.updatedGrowthXP == 20)
        #expect(reward.snapshot.care.totalTasksRewarded == 4)

        // 5. 待办轻提醒写入 isAlert == true、累加未读角标并进入 20 条最近提醒历史
        let reminder = store.deliverTodoReminder(title: "待办轻提醒 🔔", body: "到点啦：「提交日报」", now: base.addingTimeInterval(150))
        #expect(reminder.bubble?.isAlert == true)
        #expect(reminder.snapshot.unreadCount == 1)
        #expect(reminder.snapshot.recentAlerts.first?.title == "待办轻提醒 🔔")
    }
}
